/// Live readings, faults and identity decoded from controller memory.
library;

import 'dart:math' as math;

import 'fields.dart';
import 'memory.dart';

/// One fault the controller can report in its fault word.
class Fault {
  const Fault(this.bit, this.code, this.title, this.advice);
  final int bit;
  final String code;
  final String title;
  final String advice;
}

const int brakeBit = 15;
const int faultMask = 0xFFFF & ~(1 << brakeBit);

const List<Fault> faultTable = [
  Fault(0, '1', 'Motor position sensor', 'Check the hall sensor plug between motor and controller.'),
  Fault(1, '2', 'Throttle', 'Throttle voltage is outside its range. Check the throttle plug and wiring.'),
  Fault(2, '3', 'Current protection restart', 'The controller cut current and restarted. Ease off; if it repeats, lower the current limits.'),
  Fault(3, '4', 'Phase current surge', 'A current spike reached the motor. Stop and check the phase wires.'),
  Fault(4, '5 / 18', 'Battery voltage out of range', 'Pack voltage is above or below the protection limits. Check charge level and connections.'),
  Fault(5, '6', 'Anti-theft alarm', 'The anti-theft input is active.'),
  Fault(6, '7', 'Motor too hot', 'Stop and let the motor cool before riding on.'),
  Fault(7, '8', 'Controller too hot', 'Stop and let the controller cool. Check it has airflow.'),
  Fault(8, '9', 'Phase current overflow', 'Motor current exceeded what the controller can measure. Lower the motor current limit.'),
  Fault(9, '10', 'Phase zero-point', 'Current sensing is off at rest. If it persists the controller needs service.'),
  Fault(10, '11 / 17', 'Phase short or phase loss', 'A motor phase is shorted or disconnected. Do not ride; check the three thick motor wires.'),
  Fault(11, '12', 'Battery current zero-point', 'Current sensing is off at rest. If it persists the controller needs service.'),
  Fault(12, '13', 'Power stage, high side', 'A power transistor fault. Do not ride.'),
  Fault(13, '14', 'Power stage, low side', 'A power transistor fault. Do not ride.'),
  Fault(14, '15 / 16', 'Peak current protection', 'The hardware over-current trip fired. Reduce current limits or field weakening.'),
];

List<Fault> faultsIn(int word) =>
    [for (final f in faultTable) if (word & (1 << f.bit) != 0) f];

/// A snapshot of the fast-changing values.
class Telemetry {
  const Telemetry({
    required this.rawRpm,
    required this.motorRpm,
    required this.volts,
    required this.amps,
    required this.phaseA,
    required this.phaseC,
    required this.throttleDepth,
    required this.mode,
    required this.reverse,
    required this.faultWord,
    required this.modulation,
    this.throttleVolts,
    this.controllerTempC,
    this.motorTempC,
    this.chargePct,
  });

  /// Speed word exactly as sent.
  final int rawRpm;

  /// Motor shaft speed. Controllers report hub motors as if they had four
  /// pole pairs, so high pole counts are corrected here.
  final double motorRpm;
  final double volts;

  /// Battery current: positive drawing, negative charging.
  final double amps;
  final double phaseA;
  final double phaseC;
  final int throttleDepth;
  final double? throttleVolts;

  /// 1..3 as selected on the bike's mode switch.
  final int mode;
  final bool reverse;
  final int faultWord;

  /// 0..1, how much of the available voltage the controller is applying.
  final double modulation;
  final double? controllerTempC;
  final double? motorTempC;
  final int? chargePct;

  double get watts => volts * amps;
  bool get brake => faultWord & (1 << brakeBit) != 0;
  int get faultBits => faultWord & faultMask;
  List<Fault> get faults => faultsIn(faultBits);
  bool get moving => rawRpm.abs() > 30;

  static Telemetry? fromMemory(ControllerMemory m) {
    final status = m.word(0xE2), fault = m.word(0xE3), rpmW = m.word(0xE5);
    final v = m.word(0xE8), a = m.word(0xEA);
    if (status == null || fault == null || rpmW == null || v == null || a == null) return null;

    final rawRpm = field('rpm').raw(rpmW);
    final poles = m.word(0x14) == null ? 4 : field('pole_pairs').raw(m.word(0x14)!);
    final motorRpm = poles >= 16 ? rawRpm * 4 / poles : rawRpm.toDouble();

    double phase(int v24) => 1.953125 * math.sqrt(v24);
    final f0 = m.word(0xF0) ?? 0, f1 = m.word(0xF1) ?? 0, f2 = m.word(0xF2) ?? 0;
    final pa = ((f0 & 0xFF) << 16) | (f0 & 0xFF00) | (f1 & 0xFF);
    final pc = ((f1 >> 8) << 16) | ((f2 & 0xFF) << 8) | (f2 >> 8);

    double? temp(String id, int lo, int hi) {
      final f = field(id);
      final w = m.word(f.addr);
      if (w == null) return null;
      final t = f.raw(w);
      return (t < lo || t > hi) ? null : t.toDouble();
    }

    final soc = m.word(0xF5) == null ? null : field('soc').raw(m.word(0xF5)!);
    final tv = m.word(0x82);

    return Telemetry(
      rawRpm: rawRpm,
      motorRpm: motorRpm,
      volts: v * 0.1,
      amps: field('amps').raw(a) * 0.25,
      phaseA: phase(pa),
      phaseC: phase(pc),
      throttleDepth: m.word(0xED) ?? 0,
      throttleVolts: tv == null ? null : tv * 0.01,
      mode: ((status >> 2) & 3) + 1,
      reverse: status & 0x02 != 0,
      faultWord: fault,
      modulation: (((m.word(0xE4) ?? 0) & 0xFF) / 128).clamp(0.0, 1.0),
      controllerTempC: temp('mos_temp', -40, 150),
      motorTempC: temp('motor_temp', -40, 220),
      chargePct: (soc == null || soc > 100) ? null : soc,
    );
  }
}

/// Converts motor speed to road speed.
class SpeedCalibration {
  const SpeedCalibration({required this.wheelCircumferenceM, required this.reduction});

  final double wheelCircumferenceM;

  /// Motor revolutions per wheel revolution.
  final double reduction;

  double kmh(double motorRpm) => motorRpm / reduction * wheelCircumferenceM * 60 / 1000;

  /// The tyre size and reduction stored in the controller, when they look sane.
  static SpeedCalibration? fromImage(MemoryImage img) {
    final rim = img.valueOf('rim_inches'), width = img.valueOf('tyre_width');
    final aspect = img.valueOf('tyre_aspect'), red = img.valueOf('reduction');
    if (rim == null || width == null || aspect == null || red == null) return null;
    if (rim < 6 || rim > 26 || width < 40 || width > 320 || aspect < 20 || aspect > 110) return null;
    if (red < 0.5 || red > 40) return null;
    final diameterMm = rim * 25.4 + 2 * width * aspect / 100;
    return SpeedCalibration(wheelCircumferenceM: math.pi * diameterMm / 1000, reduction: red);
  }
}

/// Who the controller says it is.
class Identity {
  const Identity({
    required this.hardware,
    required this.series,
    required this.revision,
    required this.customCode,
    required this.specialCode,
    required this.parameterSet,
    required this.serial,
    required this.hwVolts,
    required this.hwLineAmps,
    required this.hwPhaseAmps,
  });

  final String hardware;
  final String series;
  final int revision;
  final String customCode;
  final String specialCode;
  final int parameterSet;
  final String serial;
  final double hwVolts;
  final double hwLineAmps;
  final double hwPhaseAmps;

  /// Hardware generation plus firmware series and revision, e.g. `HA80`.
  /// Controllers with the same key share a memory layout.
  String get firmwareKey => '$hardware$series$revision';

  static const List<int> requiredAddrs = [0x20, 0x63, 0x64, 0x67, 0x6E, 0x86, 0x87, 0xA1, 0xAA];

  static Identity? fromImage(MemoryImage img) {
    if (requiredAddrs.any((a) => img[a] == null)) return null;
    String ch(String id) {
      final c = img.rawOf(id)!;
      return (c >= 32 && c < 127) ? String.fromCharCode(c) : '?';
    }

    final sb = StringBuffer();
    for (var a = 0xA1; a <= 0xAA; a++) {
      final w = img[a];
      if (w == null) continue;
      for (final c in [w & 0xFF, w >> 8]) {
        if (c >= 32 && c < 127) sb.writeCharCode(c);
      }
    }
    return Identity(
      hardware: ch('hw_char'),
      series: ch('fw_char'),
      revision: img.rawOf('fw_rev')!,
      customCode: ch('custom0') + ch('custom1'),
      specialCode: ch('special_code'),
      parameterSet: img.rawOf('param_set')!,
      serial: sb.toString().trim(),
      hwVolts: img.valueOf('hw_voltage_max')!,
      hwLineAmps: img.valueOf('hw_line_max')!,
      hwPhaseAmps: img.valueOf('hw_phase_max')!,
    );
  }

  DateTime? lastSaved(MemoryImage img) => savedAt(img);

  static DateTime? savedAt(MemoryImage img) {
    final y = img.valueOf('stamp_year'), mo = img.rawOf('stamp_month'), d = img.rawOf('stamp_day');
    final h = img.rawOf('stamp_hour'), mi = img.rawOf('stamp_minute'), s = img.rawOf('stamp_second');
    if (y == null || mo == null || d == null || h == null || mi == null || s == null) return null;
    if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi > 59 || s > 59) return null;
    return DateTime(y.round(), mo, d, h, mi, s);
  }
}

/// What a controller's advertised model name says about its rating, e.g.
/// `SM48V70A_81_CZH;30` is a 48 V, 70 A unit.
class Nameplate {
  const Nameplate(this.volts, this.amps);
  final int volts;
  final int amps;

  static Nameplate? parse(String? name) {
    if (name == null) return null;
    final m = RegExp(r'(\d{2,3})V(\d{2,4})A').firstMatch(name);
    if (m == null) return null;
    return Nameplate(int.parse(m.group(1)!), int.parse(m.group(2)!));
  }
}

/// Firmware on which another project has written settings, saved them and
/// confirmed the result after a power cycle. Anything else has to pass the
/// app's own layout check before writes are offered.
const Map<String, String> verifiedFirmware = {
  'HA80': 'Written, saved and power-cycled on a 72 V 150 A unit by the trailtune project (2026-11).',
};
