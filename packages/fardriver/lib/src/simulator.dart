/// A controller that exists only in software. It speaks the same bytes as the
/// real thing, keeps working memory and flash apart, and has a rough model
/// of a small 48 V bike behind it so that changing a limit visibly changes
/// the readings. Used for the demo bike and for tests.
library;

import 'dart:async';
import 'dart:math' as math;

import 'address_map.dart';
import 'crc.dart';
import 'fields.dart';
import 'frames.dart';
import 'session.dart';

class SimulatedController implements Transport {
  SimulatedController({
    Map<int, int>? flash,
    this.frameInterval = const Duration(milliseconds: 28),
    this.advertisedName = 'SM48V70A_DEMO',
    this.streamHold = const Duration(seconds: 8),
  }) : flash = Map.of(flash ?? demoFlash()) {
    ram = Map.of(this.flash);
    _timer = Timer.periodic(frameInterval, (_) => _onTick());
  }

  final Duration frameInterval;
  final String advertisedName;

  /// How long the status stream keeps going after the last greeting.
  final Duration streamHold;

  /// What survives a power cycle.
  final Map<int, int> flash;

  /// What the controller is running on right now.
  late Map<int, int> ram;

  final List<int> second = List<int>.generate(secondSectionWords, (i) => i == 17 ? 61440 : (i == 19 ? 64 : 0));

  // Rider inputs.
  double throttle = 0;
  int mode = 3;
  bool brake = false;

  /// Extra fault bits to report, for demonstrating and testing fault handling.
  int faultBits = 0;

  // Test hooks.
  /// Writes to these addresses are silently ignored.
  final Set<int> deafAddrs = {};

  /// Fault bits raised as soon as the given address is written.
  final Map<int, int> faultOnWrite = {};

  /// Every address write received, in order.
  final List<(int addr, List<int> payload)> writeLog = [];

  /// System commands received other than "save".
  final List<int> otherCommands = [];
  int saves = 0;

  // Vehicle state.
  double _speed = 0; // m/s
  double _ramp = 0; // throttle after the controller's own ramp
  double _amps = 0;
  double _phase = 0;
  double _charge = 86;
  double _mosTemp = 27;
  double _motorTemp = 29;

  final _out = StreamController<List<int>>.broadcast();
  final List<int> _rx = [];
  final List<int> _pending = [];
  final List<int> _secondQueue = [];
  late final Timer _timer;
  Duration _sinceGreeting = const Duration(days: 1);
  Duration _sinceFiller = Duration.zero;
  int _slot = 0;
  bool _closed = false;

  // Firmware transfer state.
  bool inBootloader = false;
  final List<int> receivedFirmware = [];
  int _expectedBlock = 1;

  @override
  int get maxChunk => 20;

  @override
  Stream<List<int>> get incoming => _out.stream;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer.cancel();
    unawaited(_out.close());
  }

  /// Switches the bike off and on: working memory is reloaded from flash.
  void powerCycle() {
    ram = Map.of(flash);
    _sinceGreeting = const Duration(days: 1);
    _speed = 0;
    _ramp = 0;
    _amps = 0;
    _phase = 0;
    throttle = 0;
    faultBits = 0;
    inBootloader = false;
    _rx.clear();
    _pending.clear();
    _secondQueue.clear();
  }

  double _v(String id) {
    final f = field(id);
    return f.value(ram[f.addr] ?? 0);
  }

  int _raw(String id) {
    final f = field(id);
    return f.raw(ram[f.addr] ?? 0);
  }

  // ---- host to controller -------------------------------------------------

  @override
  Future<void> send(List<int> bytes) async {
    if (_closed) return;
    _rx.addAll(bytes);
    while (_rx.isNotEmpty) {
      if (inBootloader) {
        if (!_bootloaderInput()) break;
        continue;
      }
      final start = _rx.indexOf(frameStart);
      if (start < 0) {
        _rx.clear();
        break;
      }
      if (start > 0) _rx.removeRange(0, start);
      if (_rx.length < 2) break;
      final b1 = _rx[1];
      final isWrite = b1 >= 0xC5 && b1 < 0xFD;
      final len = isWrite ? (b1 - 0xC0) + 2 : 8;
      if (_rx.length < len) break;
      final frame = _rx.sublist(0, len);
      var ok = false;
      if (isWrite) {
        final c = crc16(frame, end: len - 2);
        ok = frame[len - 2] == (c & 0xFF) && frame[len - 1] == (c >> 8) && frame[2] == frame[3];
        if (ok) _onWrite(frame[2], frame.sublist(4, len - 2));
      } else {
        final s = sum16(frame, end: 6) & 0xFF;
        ok = frame[2] == ((~b1) & 0xFF) && frame[6] == s && frame[7] == ((~s) & 0xFF);
        if (ok) _onCommand(b1, frame[3], frame[4], frame[5]);
      }
      _rx.removeRange(0, ok ? len : 1);
    }
  }

  void _onCommand(int cmd, int sub, int v1, int v2) {
    if (cmd == 0x13 && sub == 0x07) {
      _sinceGreeting = Duration.zero;
      if (v1 == 0x0A && v2 == 0x38 && _secondQueue.isEmpty) {
        _secondQueue.addAll([for (var id = secondSectionFirstId; id <= secondSectionLastId; id++) id]);
      }
    }
  }

  void _onWrite(int addr, List<int> payload) {
    writeLog.add((addr, List.of(payload)));
    if (faultOnWrite.containsKey(addr)) faultBits |= faultOnWrite[addr]!;
    if (addr == commandAddr && payload.length == 2 && payload[0] == 0x88) {
      final cmd = payload[1];
      if (cmd == 0x04) {
        _saveToFlash();
      } else if (cmd == 0x05) {
        inBootloader = true;
        receivedFirmware.clear();
        _expectedBlock = 1;
      } else {
        otherCommands.add(cmd);
      }
      return;
    }
    if (deafAddrs.contains(addr) || addr >= 0xD6) return;
    for (var i = 0; i + 1 < payload.length; i += 2) {
      ram[addr + i ~/ 2] = payload[i] | (payload[i + 1] << 8);
    }
  }

  void _saveToFlash() {
    saves++;
    ram[saveCountAddr] = ((ram[saveCountAddr] ?? 0) + 1) & 0xFFFF;
    ram[commandAddr] = 0x0488;
    final sum = <int>[];
    for (final a in hebAddrs) {
      if (a == saveCountAddr || (a >= 0x22 && a <= 0x24) || a == 0xB9 || volatileAddrs.contains(a)) continue;
      final w = ram[a] ?? 0;
      sum
        ..add(w & 0xFF)
        ..add(w >> 8);
    }
    ram[0xB9] = crc16(sum, seed: 0x1D0F);
    for (final a in hebAddrs) {
      flash[a] = ram[a] ?? 0;
    }
  }

  // ---- controller to host -------------------------------------------------

  void _onTick() {
    if (_closed) return;
    _sinceGreeting += frameInterval;
    if (inBootloader) return;
    final dt = frameInterval.inMicroseconds / 1e6;
    _step(dt > 0 ? dt : 0.028);

    if (_sinceGreeting > streamHold) {
      _sinceFiller += frameInterval;
      if (_sinceFiller >= const Duration(milliseconds: 250)) {
        _sinceFiller = Duration.zero;
        _out.add(const [0x18, 0xF8, 0x80, 0x06, 0x00, 0x60, 0x00, 0x06, 0x00, 0xF8, 0x98, 0x00, 0x18, 0x66, 0x00, 0x00, 0x06, 0xFE]);
      }
      return;
    }

    _pending.addAll(_statusFrame(_slot));
    _slot = (_slot + 1) % flashReadAddr.length;
    if (_secondQueue.isNotEmpty) {
      final id = _secondQueue.removeAt(0);
      final base = (id - secondSectionFirstId) * 6;
      _pending.addAll(_frame(id, second.sublist(base, base + 6)));
    }
    // The real module delivers two frames per notification.
    if (_pending.length >= 32) {
      _out.add(List.of(_pending));
      _pending.clear();
    }
  }

  List<int> _frame(int id, List<int> six) => sealCrc16([
        frameStart,
        0x80 | id,
        for (final w in six) ...[w & 0xFF, (w >> 8) & 0xFF],
      ]);

  List<int> _statusFrame(int id) {
    final addr = flashReadAddr[id];
    _refreshLive();
    return _frame(id, [for (var i = 0; i < 6; i++) ram[addr + i] ?? 0]);
  }

  int _u16(num v) => v.round() & 0xFFFF;

  void _refreshLive() {
    final rpm = _motorRpm;
    ram[0xE2] = 0x01 | ((mode - 1) << 2) | (0x18 << 8);
    ram[0xE3] = faultBits | (brake ? 1 << brakeBitIndex : 0);
    final duty = (rpm / math.max(1, _v('rated_speed'))).clamp(0.0, 1.0);
    ram[0xE4] = (duty * 128).round();
    ram[0xE5] = _u16(rpm);
    ram[0xE6] = 0;
    ram[0xE7] = _u16(-_phase * 2);
    ram[0xE8] = _u16(_packVolts * 10);
    ram[0xE9] = 0;
    ram[0xEA] = _u16(_amps * 4);
    ram[0xEB] = 0;
    ram[0xEC] = 0;
    ram[0xED] = (_ramp * 1000).round();
    final sq = math.pow(_phase / 1.953125, 2).round().clamp(0, 0xFFFFFF);
    ram[0xEE] = brake ? 0x0200 : 0;
    ram[0xEF] = 0;
    ram[0xF0] = ((sq >> 16) & 0xFF) | (((sq >> 8) & 0xFF) << 8);
    ram[0xF1] = (sq & 0xFF) | (((sq >> 16) & 0xFF) << 8);
    ram[0xF2] = ((sq >> 8) & 0xFF) | ((sq & 0xFF) << 8);
    ram[0xF3] = _u16(_packVolts * 16);
    ram[0x82] = (80 + throttle * 320).round();
    ram[0xDB] = _u16(_mosTemp);
    ram[0xF4] = _u16(_motorTemp);
    ram[0xF5] = (_charge.round().clamp(0, 100) << 8) | 0x70;
  }

  static const int brakeBitIndex = 15;

  // ---- vehicle model ------------------------------------------------------

  static const double _mass = 112; // bike and rider, kg
  static const double _kTorque = 0.0573; // N·m per phase amp
  static const double _packOhms = 0.045;

  double get _reduction => _v('reduction') > 0.5 ? _v('reduction') : 5.9;

  double get _circumference {
    final d = _v('rim_inches') * 25.4 + 2 * _v('tyre_width') * _v('tyre_aspect') / 100;
    return d > 100 ? math.pi * d / 1000 : 1.46;
  }

  double get _motorRpm => _speed * 60 / _circumference * _reduction;
  double get _packVolts => 42 + 12.6 * _charge / 100 - _amps * _packOhms;

  double _curve(double rpm) {
    final i = (rpm / 500).floor();
    double at(int k) {
      if (k <= 0) return _v('power_0');
      if (k > 18) return 0;
      return _v(powerCurveId(k * 500));
    }

    final a = at(i), b = at(i + 1);
    return (a + (b - a) * (rpm / 500 - i)).clamp(0.0, 100.0) / 100;
  }

  void _step(double dt) {
    // The controller's throttle ramp: a bigger pickup step closes the gap faster.
    final up = _v('throttle_accel') / 64 * 2.6, down = _v('throttle_decel') / 64 * 3.2;
    final profile = _raw('throttle_profile');
    final want = switch (profile) {
      1 => math.pow(throttle, 0.7).toDouble(),
      2 => math.pow(throttle, 1.5).toDouble(),
      _ => throttle,
    };
    _ramp += ((want - _ramp).clamp(-down * dt, up * dt));

    final lineLimit = _v('line_current') * (mode == 1 ? _v('low_line_ratio') : (mode == 2 ? _v('mid_line_ratio') : 100)) / 100;
    final phaseLimit =
        _v('phase_current') * (mode == 1 ? _v('low_phase_ratio') : (mode == 2 ? _v('mid_phase_ratio') : 100)) / 100;
    final modeSpeed = mode == 1 ? _v('low_speed') : (mode == 2 ? _v('mid_speed') : _v('high_speed'));
    final top = math.min(modeSpeed, _v('speed_limiter'));

    final rpm = _motorRpm;
    final omega = rpm * 2 * math.pi / 60;
    final taper = ((top + 120 - rpm) / 120).clamp(0.0, 1.0);
    var phase = phaseLimit * _ramp * _curve(rpm) * taper;
    if (brake || faultBits != 0) phase = 0;

    var torque = phase * _kTorque;
    var watts = torque * omega / 0.9;
    final maxWatts = lineLimit * _packVolts;
    if (watts > maxWatts && omega > 1) {
      watts = maxWatts;
      torque = watts * 0.9 / omega;
      phase = torque / _kTorque;
    }
    var amps = watts / math.max(30, _packVolts) + (_ramp > 0.01 ? 0.6 : 0.15);

    var regenForce = 0.0;
    if (brake && _raw('regen_mode') == 2 && rpm > 150) {
      final regenAmps = math.min(_v('regen_normal'), _v('regen_max')) * (rpm / 1500).clamp(0.2, 1.0);
      amps = -regenAmps;
      regenForce = regenAmps * _packVolts * 0.85 / math.max(1.0, _speed);
      phase = regenAmps * 2.2;
    }

    final wheelRadius = _circumference / (2 * math.pi);
    final drive = torque * _reduction / wheelRadius;
    final drag = (_speed > 0.05 ? 24.0 : 0.0) + 0.36 * _speed * _speed;
    final brakeForce = brake ? 420.0 : 0.0;
    _speed = math.max(0, _speed + (drive - drag - brakeForce - regenForce) / _mass * dt);

    _amps += (amps - _amps) * math.min(1, dt * 9);
    _phase += (phase - _phase) * math.min(1, dt * 12);
    _charge = (_charge - _amps * dt / 3600 / math.max(1, _v('battery_capacity')) * 100).clamp(0.0, 100.0);
    _mosTemp += (_phase * _phase * 4.5e-5 - (_mosTemp - 26) * 0.02) * dt;
    _motorTemp += (_phase * _phase * 2.6e-5 - (_motorTemp - 26) * 0.006) * dt;
  }

  // ---- firmware transfer (as documented by the community; see firmware.dart)

  bool _bootloaderInput() {
    if (_rx.length < 2) return false;
    if (_rx[0] != 0x5A) {
      _rx.removeAt(0);
      return true;
    }
    if (_rx[1] == 0xBB) {
      if (_rx.length < 8) return false;
      _rx.removeRange(0, 8);
      return true;
    }
    if (_rx[1] != 0xA5) {
      _rx.removeAt(0);
      return true;
    }
    const len = 3 + 2048 + 4;
    if (_rx.length < len) return false;
    final index = _rx[2];
    final data = _rx.sublist(3, 3 + 2048);
    final sent = _rx[len - 4] | (_rx[len - 3] << 8) | (_rx[len - 2] << 16) | (_rx[len - 1] << 24);
    _rx.removeRange(0, len);
    final good = crc32Block(index, data) == sent;
    final isTable = data[484] == 0xAA && data[485] == 0x55 && data[486] == 0xFF;
    if (!good) {
      _ack(0x7C, sent, index: index);
    } else if (index != (_expectedBlock & 0xFF)) {
      _ack(0x7D, sent, index: index);
    } else if (isTable) {
      // Update complete: restart into the new program.
      inBootloader = false;
      _sinceGreeting = const Duration(days: 1);
      for (final m in [flash, ram]) {
        m[0x87] = (m[0x87]! & 0xFF) | ((((m[0x87]! >> 8) + 1) & 0xFF) << 8);
      }
      _ack(index, sent);
    } else {
      receivedFirmware.addAll(data);
      _expectedBlock++;
      _ack(index, sent);
    }
    return true;
  }

  void _ack(int code, int crc, {int? index}) {
    final body = [
      frameStart, 0x1F, code, index ?? code, //
      crc & 0xFF, (crc >> 8) & 0xFF, (crc >> 16) & 0xFF, (crc >> 24) & 0xFF, 0, 0, 0, 0, 0, 0,
    ];
    final s = sum16(body);
    _out.add([...body, s >> 8, s & 0xFF]);
  }
}

/// Factory settings for the demo bike: a made-up 48 V, 70 A controller. The
/// values are plausible for a small electric dirt bike but are not a copy of
/// any real machine's tune.
Map<int, int> demoFlash() {
  int pair(int lo, int hi) => (lo & 0xFF) | ((hi & 0xFF) << 8);
  final m = <int, int>{
    0x00: 256, 0x01: 256, 0x02: 262, 0x03: 270, 0x04: 262, 0x05: 3,
    0x06: 0, 0x07: pair(9, 10), 0x08: pair(22, 78), 0x09: 1, 0x0A: 49, 0x0B: 19280,
    0x0C: 304, 0x0D: 896, 0x0E: 1250, 0x0F: pair(4, 8), 0x10: pair(12, 40), 0x11: pair(80, 120),
    0x12: 900, 0x13: 500, 0x14: 5, 0x15: 4300, 0x16: 1200, 0x17: 480,
    0x18: 3600, 0x19: 200, 0x1A: 0x2B01, 0x1B: 329, 0x1C: 23, 0x1D: 32,
    0x1E: 64, 0x1F: 420, 0x20: pair(0x43, 0x5A), 0x21: 21623, 0x22: pair(26, 3), 0x23: pair(14, 9),
    0x24: pair(26, 53), 0x25: 600, 0x26: 240, 0x27: 640, 0x28: 1900, 0x29: 360,
    0x2A: 3100, 0x2B: 64, 0x2C: 0, 0x2D: 600, 0x2E: 10000, 0x2F: 48,
    0x30: 2, 0x31: 4, 0x32: pair(64, 96), 0x33: pair(83, 109), 0x34: 50, 0x35: 33000,
    0x63: 280, 0x64: 720, 0x65: 8199, 0x66: 300, 0x67: 480, 0x68: 20257,
    0x69: 62704, 0x6A: 63338, 0x6B: 62975, 0x6C: 5000, 0x6D: 4120, 0x6E: pair(0x31, 0x5A),
    0x7C: 257, 0x7D: 1840, 0x7E: 0, 0x7F: 39867, 0x80: 64556, 0x81: 0,
    0x82: 80, 0x83: 580, 0x84: pair(160, 140), 0x85: pair(100, 80), 0x86: pair(0, 0x48), 0x87: pair(0x3B, 30),
    0x88: pair(100, 100), 0x89: pair(100, 98), 0x8A: pair(96, 94), 0x8B: pair(92, 88), 0x8C: pair(82, 74),
    0x8D: pair(60, 1),
    0x92: 0xF6F6, 0x93: 0xF6F6, 0x94: 0xF1F1, 0x95: 0xECF1, 0x96: 0xECEC,
    0x9C: 5648, 0x9D: 0, 0x9E: 53, 0x9F: 106,
    0xA0: 0x0488, 0xAB: 0, 0xAD: 176,
    0xB5: 199, 0xB8: 32769, 0xB9: 10699, 0xBB: 64, 0xBC: 43090, 0xBD: 16409,
    0xBE: 33024, 0xBF: 5000, 0xC0: 17500, 0xC1: 5000, 0xC2: 36, 0xC3: 748,
    0xC4: 18432, 0xC5: 24320, 0xC6: 512, 0xC7: 512, 0xC8: 256, 0xC9: 32768,
    0xCA: 65365, 0xCB: 3403, 0xCC: 24, 0xCD: 6656, 0xCE: 14976, 0xCF: 64,
    0xD0: 24840, 0xD1: pair(2, 0), 0xD2: pair(100, 12), 0xD3: pair(0, 80), 0xD4: 5900, 0xD5: 1081,
    0xD6: 65535, 0xD7: 256, 0xD8: 12352, 0xD9: 1040, 0xDA: 0,
    0xF6: 6769, 0xF7: 5893, 0xF8: 2062, 0xF9: 181, 0xFA: 2078, 0xFB: 2079, 0xFC: 0, 0xFD: 65535, 0xFE: 8705,
  };
  const serial = 'DEMO4870260314000001';
  for (var i = 0; i < 10; i++) {
    m[0xA1 + i] = pair(serial.codeUnitAt(2 * i), serial.codeUnitAt(2 * i + 1));
  }
  for (final b in parameterBlocks) {
    for (var k = 0; k < 6; k++) {
      m.putIfAbsent(b + k, () => 0);
    }
  }
  return m;
}
