/// A live conversation with one controller: keeps the stream alive, fills in
/// memory, and performs every write as "send, read back, watch for faults".
library;

import 'dart:async';
import 'dart:math' as math;

import 'address_map.dart';
import 'changes.dart';
import 'fields.dart';
import 'frames.dart';
import 'memory.dart';
import 'policy.dart';
import 'telemetry.dart';

/// A byte pipe to the controller. Bluetooth, the built-in simulator and
/// recorded sessions all look the same from here.
abstract class Transport {
  Stream<List<int>> get incoming;

  /// Sends one piece of at most [maxChunk] bytes.
  Future<void> send(List<int> bytes);
  Future<void> close();

  /// Largest write the link takes in one go.
  int get maxChunk => 20;
}

enum LinkPhase {
  /// Greeting sent, nothing valid received yet.
  waiting,

  /// Frames are arriving; memory is still filling in.
  reading,

  /// Every parameter block has been read twice with matching contents.
  ready,

  /// Frames stopped arriving.
  silent,

  /// An older controller generation this app does not interpret.
  legacy,

  /// The Bluetooth module is in its AT command mode, not passing data.
  adapterMode,
  closed,
}

class SessionConfig {
  const SessionConfig({
    this.keepAlive = const Duration(milliseconds: 750),
    this.greetingGap = const Duration(milliseconds: 120),
    this.chunkGap = const Duration(milliseconds: 10),
    this.verifyTimeout = const Duration(seconds: 6),
    this.faultWatch = const Duration(seconds: 6),
    this.faultWatchPower = const Duration(seconds: 10),
    this.saveTimeout = const Duration(seconds: 8),
    this.silentAfterTicks = 4,
    this.secondSectionTries = 8,
  });

  /// Timings short enough for tests against the simulator.
  const SessionConfig.fast()
      : keepAlive = const Duration(milliseconds: 40),
        greetingGap = const Duration(milliseconds: 2),
        chunkGap = Duration.zero,
        verifyTimeout = const Duration(milliseconds: 1500),
        faultWatch = const Duration(milliseconds: 150),
        faultWatchPower = const Duration(milliseconds: 200),
        saveTimeout = const Duration(milliseconds: 1500),
        silentAfterTicks = 6,
        secondSectionTries = 8;

  final Duration keepAlive;
  final Duration greetingGap;
  final Duration chunkGap;
  final Duration verifyTimeout;
  final Duration faultWatch;
  final Duration faultWatchPower;
  final Duration saveTimeout;
  final int silentAfterTicks;
  final int secondSectionTries;
}

enum ApplyOutcome {
  applied,
  nothingToDo,

  /// A precondition or rule stopped it before anything was sent.
  refused,

  /// A value did not read back as written.
  writeFailed,

  /// The controller raised a fault during the watch that follows a write.
  faulted,
}

class ApplyResult {
  const ApplyResult(
    this.outcome, {
    this.message = '',
    this.wordsWritten = 0,
    this.reverted = true,
    this.faults = const [],
    this.brakeOn = false,
    this.before,
  });

  final ApplyOutcome outcome;
  final String message;
  final int wordsWritten;

  /// After a failure: whether everything already written was put back.
  final bool reverted;
  final List<Fault> faults;

  /// The brake signal was on when the watch ended.
  final bool brakeOn;

  /// Memory as it was just before the first write.
  final MemoryImage? before;

  bool get ok => outcome == ApplyOutcome.applied || outcome == ApplyOutcome.nothingToDo;
}

class SaveResult {
  const SaveResult(this.ok, this.message, {this.countBefore, this.countAfter});
  final bool ok;
  final String message;
  final int? countBefore;
  final int? countAfter;
}

class ControllerSession {
  ControllerSession(this.transport, {this.config = const SessionConfig()});

  final Transport transport;
  final SessionConfig config;
  final FrameDecoder decoder = FrameDecoder();
  final ControllerMemory memory = ControllerMemory();

  LinkPhase _phase = LinkPhase.waiting;
  LinkPhase get phase => _phase;

  Telemetry? telemetry;
  Identity? identity;

  /// Frames per second over the last keep-alive interval.
  double frameRate = 0;

  final _telemetry = StreamController<Telemetry>.broadcast();
  final _phases = StreamController<LinkPhase>.broadcast();
  final _blocks = StreamController<int>.broadcast();
  final _acks = StreamController<UpgradeAck>.broadcast();

  Stream<Telemetry> get telemetryStream => _telemetry.stream;
  Stream<LinkPhase> get phases => _phases.stream;

  /// Start address of each parameter block as it is read.
  Stream<int> get blockReads => _blocks.stream;
  Stream<UpgradeAck> get upgradeAcks => _acks.stream;

  StreamSubscription<List<int>>? _sub;
  Timer? _timer;
  Future<void> _sendChain = Future.value();
  int _ticksSinceFrame = 0;
  int _framesThisTick = 0;
  int _tick = 0;
  int _secondRequests = 0;
  int _legacyFrames = 0;
  bool _busy = false;
  bool _closed = false;
  bool _paused = false;

  bool get busy => _busy;

  /// True while live values are recent enough to act on.
  bool get fresh => _phase == LinkPhase.ready && _ticksSinceFrame <= 1;

  Future<void> start() async {
    _sub = transport.incoming.listen(_onBytes, onDone: () => _setPhase(LinkPhase.closed), onError: (_) {});
    for (var i = 0; i < 3 && !_closed; i++) {
      await _send(Tx.open);
      await Future<void>.delayed(config.greetingGap);
    }
    if (_closed) return;
    _timer = Timer.periodic(config.keepAlive, (_) => _onTick());
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    unawaited(_sub?.cancel());
    _setPhase(LinkPhase.closed);
    await transport.close();
    unawaited(_telemetry.close());
    unawaited(_phases.close());
    unawaited(_blocks.close());
    unawaited(_acks.close());
  }

  /// Stops the keep-alive and all normal traffic, for a firmware transfer.
  void pauseTraffic() => _paused = true;
  void resumeTraffic() => _paused = false;

  /// Sends bytes exactly as given. Only the firmware engine uses this.
  Future<void> sendRaw(List<int> bytes) => _send(bytes);

  void _setPhase(LinkPhase p) {
    if (_phase == p) return;
    _phase = p;
    if (!_phases.isClosed) _phases.add(p);
  }

  void _onTick() {
    if (_closed) return;
    _tick++;
    frameRate = _framesThisTick * 1000 / math.max(1, config.keepAlive.inMilliseconds);
    _framesThisTick = 0;
    _ticksSinceFrame++;
    if (_paused) return;

    if (_ticksSinceFrame >= config.silentAfterTicks &&
        (_phase == LinkPhase.reading || _phase == LinkPhase.ready)) {
      _setPhase(LinkPhase.silent);
    }
    unawaited(_send(Tx.keepAlive).catchError((_) {}));
    final wantsSecond = (_phase == LinkPhase.ready || _phase == LinkPhase.reading) &&
        !memory.secondComplete &&
        _secondRequests < config.secondSectionTries;
    if (wantsSecond && _tick % 3 == 0) {
      _secondRequests++;
      unawaited(_send(Tx.requestSecondSection).catchError((_) {}));
    }
  }

  void _onBytes(List<int> chunk) {
    if (_closed) return;
    for (final e in decoder.feed(chunk)) {
      switch (e) {
        case StatusFrame():
          _onStatus(e);
        case LegacyFrame():
          _legacyFrames++;
          if (_legacyFrames >= 5 && decoder.goodFrames == _legacyFrames) _setPhase(LinkPhase.legacy);
        case UpgradeAck():
          if (!_acks.isClosed) _acks.add(e);
        case AdapterInAtMode():
          _setPhase(LinkPhase.adapterMode);
        case IdleFiller():
          break;
      }
    }
  }

  void _onStatus(StatusFrame f) {
    _ticksSinceFrame = 0;
    _framesThisTick++;
    if (f.isSecondSection) {
      memory.putSecond(f.id, f.words);
      return;
    }
    final addr = f.address;
    if (addr == null) return;
    memory.putBlock(addr, f.words);

    if (_phase == LinkPhase.waiting || _phase == LinkPhase.silent || _phase == LinkPhase.adapterMode) {
      _setPhase(memory.complete ? LinkPhase.ready : LinkPhase.reading);
    }
    if (_phase == LinkPhase.reading && memory.complete) {
      identity = Identity.fromImage(memory.image());
      _setPhase(LinkPhase.ready);
    }

    if (telemetryBlocks.contains(addr)) {
      if (addr == 0xEE) {
        final t = Telemetry.fromMemory(memory);
        if (t != null) {
          telemetry = t;
          if (!_telemetry.isClosed) _telemetry.add(t);
        }
      }
    } else if (!_blocks.isClosed) {
      _blocks.add(addr);
    }
  }

  Future<void> _send(List<int> frame) {
    final done = _sendChain.then((_) async {
      if (_closed) return;
      final n = transport.maxChunk;
      for (var i = 0; i < frame.length; i += n) {
        await transport.send(frame.sublist(i, math.min(i + n, frame.length)));
        if (i + n < frame.length && config.chunkGap > Duration.zero) {
          await Future<void>.delayed(config.chunkGap);
        }
      }
    });
    _sendChain = done.catchError((_) {});
    return done;
  }

  /// Completes once the controller is fully read, with the second settings
  /// section if it arrives in time.
  Future<MemoryImage?> readAll({Duration timeout = const Duration(seconds: 25)}) async {
    final stop = Completer<void>();
    final timer = Timer(timeout, () {
      if (!stop.isCompleted) stop.complete();
    });
    bool done() =>
        _phase == LinkPhase.ready &&
        (memory.secondComplete || _secondRequests >= config.secondSectionTries);
    while (!done() && !stop.isCompleted && !_closed) {
      await Future.any([stop.future, Future<void>.delayed(config.keepAlive)]);
    }
    timer.cancel();
    return _phase == LinkPhase.ready ? memory.image() : null;
  }

  /// Waits until [test] holds for the word at [addr] on two consecutive
  /// fresh reads of its block.
  Future<bool> _confirm(int addr, bool Function(int word) test, Duration timeout) {
    final block = blockOf(addr);
    if (block == null) return Future.value(false);
    final c = Completer<bool>();
    var streak = 0;
    late final StreamSubscription<int> sub;
    late final Timer timer;
    void finish(bool ok) {
      if (c.isCompleted) return;
      timer.cancel();
      sub.cancel();
      c.complete(ok);
    }

    timer = Timer(timeout, () => finish(false));
    sub = _blocks.stream.listen((b) {
      if (b != block) return;
      final w = memory.word(addr);
      streak = (w != null && test(w)) ? streak + 1 : 0;
      if (streak >= 2) finish(true);
    });
    return c.future;
  }

  Future<bool> _writeVerified(int addr, int word) async {
    final confirmed = _confirm(addr, (w) => w == word, config.verifyTimeout);
    await _send(Tx.writeWord(addr, word));
    return confirmed;
  }

  Future<bool> _putBack(Map<int, int> previous) async {
    var all = true;
    for (final addr in previous.keys.toList().reversed) {
      if (!await _writeVerified(addr, previous[addr]!)) all = false;
    }
    return all;
  }

  String? _refusal({bool forSave = false}) {
    if (_busy) return 'Another operation is still running.';
    if (_phase != LinkPhase.ready) return 'The controller has not been fully read yet.';
    final t = telemetry;
    if (t == null || !fresh) return 'Live data has stopped arriving, so the bike\'s state is unknown.';
    if (t.moving) return 'The wheel is turning. Stop the bike before changing settings.';
    if (t.faultBits != 0) {
      return 'The controller is reporting a fault (${t.faults.map((f) => f.title).join(', ')}). Clear it first.';
    }
    if (forSave && t.brake) return 'The brake signal is on. Release the brake levers and try again.';
    return null;
  }

  /// Writes [set] to working memory. Each word is read back twice before the
  /// next is sent; a mismatch or a new fault puts everything back.
  ///
  /// Nothing here survives a power cycle until [save] is called.
  Future<ApplyResult> apply(
    ChangeSet set, {
    Policy? policy,
    bool watchFaults = true,
    void Function(int done, int total)? onProgress,
  }) async {
    final no = _refusal();
    if (no != null) return ApplyResult(ApplyOutcome.refused, message: no);
    if (set.isEmpty) return const ApplyResult(ApplyOutcome.nothingToDo);

    final before = memory.image();
    if (policy != null) {
      final broken = policy.violations(set.applyTo(before.words), current: before);
      if (broken.isNotEmpty) return ApplyResult(ApplyOutcome.refused, message: broken.join('\n'));
    }

    _busy = true;
    final previous = <int, int>{};
    try {
      final order = set.writeOrder;
      final faultsBefore = telemetry!.faultBits;
      var done = 0;
      for (final addr in order) {
        onProgress?.call(done, order.length);
        final current = memory.word(addr);
        if (current == null) continue;
        var next = current;
        for (final c in set.changesAt(addr)) {
          next = c.field.merge(next, c.to);
        }
        if (next != current) {
          if (telemetry?.moving ?? false) {
            final back = await _putBack(previous);
            return ApplyResult(ApplyOutcome.writeFailed,
                message: 'The wheel started turning, so the change was stopped.', reverted: back, before: before);
          }
          if (!await _writeVerified(addr, next)) {
            final got = memory.word(addr);
            final names = set.changesAt(addr).map((c) => c.field.name).join(', ');
            final back = await _putBack(previous);
            return ApplyResult(ApplyOutcome.writeFailed,
                message: '$names did not read back as written '
                    '(sent $next, controller holds ${got ?? 'nothing'}).',
                wordsWritten: previous.length,
                reverted: back,
                before: before);
          }
          previous[addr] = current;
        }
        done++;
      }
      onProgress?.call(order.length, order.length);

      if (watchFaults && previous.isNotEmpty) {
        final power = set.changes.any((c) => c.field.edit?.tier == Tier.power);
        final raised = await _watchForFaults(power ? config.faultWatchPower : config.faultWatch, faultsBefore);
        if (raised != 0) {
          final back = await _putBack(previous);
          return ApplyResult(ApplyOutcome.faulted,
              message: 'The controller raised a fault right after the change, so it was undone.',
              faults: faultsIn(raised),
              wordsWritten: previous.length,
              reverted: back,
              before: before);
        }
      }
      return ApplyResult(ApplyOutcome.applied,
          wordsWritten: previous.length, brakeOn: telemetry?.brake ?? false, before: before);
    } finally {
      _busy = false;
    }
  }

  Future<int> _watchForFaults(Duration time, int before) async {
    var raised = 0;
    final sub = _telemetry.stream.listen((t) => raised |= t.faultBits & ~before);
    await Future<void>.delayed(time);
    unawaited(sub.cancel());
    return raised;
  }

  /// Copies working memory to flash, the same way the vendor app's Save
  /// button does: a timestamp, then system command 04. Confirmed by the
  /// controller's own save counter going up by one.
  Future<SaveResult> save({DateTime? now}) async {
    final no = _refusal(forSave: true);
    if (no != null) return SaveResult(false, no);
    final before = memory.word(saveCountAddr);
    if (before == null) return const SaveResult(false, 'The save counter has not been read.');
    _busy = true;
    try {
      final want = (before + 1) & 0xFFFF;
      final confirmed = _confirm(saveCountAddr, (w) => w == want, config.saveTimeout);
      await _send(Tx.saveStamp(now ?? DateTime.now()));
      await Future<void>.delayed(config.chunkGap * 3);
      await _send(Tx.saveToFlash);
      final ok = await confirmed;
      final after = memory.word(saveCountAddr);
      return ok
          ? SaveResult(true, 'Saved.', countBefore: before, countAfter: after)
          : SaveResult(false,
              'The controller did not confirm the save (its save counter reads $after, expected $want). '
              'Your changes are still active but may be lost at power-off.',
              countBefore: before, countAfter: after);
    } finally {
      _busy = false;
    }
  }

  /// Proves the write path on this firmware without leaving a trace: moves
  /// one comfort setting by a single step, reads it back, and restores it.
  Future<ApplyResult> writeSelfTest() async {
    final f = field('throttle_accel');
    final img = memory.image();
    final raw = img.raw(f);
    if (raw == null) return const ApplyResult(ApplyOutcome.refused, message: 'Throttle pickup has not been read.');
    final probe = raw >= 224 ? raw - 1 : raw + 1;
    final there = await apply(ChangeSet.fromDraft(img, {f.id: probe}), watchFaults: false);
    if (!there.ok) return there;
    final back = await apply(ChangeSet.fromDraft(memory.image(), {f.id: raw}), watchFaults: false);
    if (!back.ok) {
      return ApplyResult(back.outcome,
          message: 'The test value was written but could not be put back. '
              'Switch the bike off and on to restore it. ${back.message}',
          reverted: false);
    }
    return there;
  }
}
