import 'dart:async';
import 'dart:typed_data';

import 'package:fardriver/fardriver.dart';
import 'package:test/test.dart';

const tick = Duration(milliseconds: 1);

Future<(SimulatedController, ControllerSession, MemoryImage)> connect() async {
  final sim = SimulatedController(frameInterval: tick);
  final s = ControllerSession(sim, config: const SessionConfig.fast());
  await s.start();
  final img = await s.readAll(timeout: const Duration(seconds: 5));
  expect(img, isNotNull, reason: 'controller should be fully read');
  return (sim, s, img!);
}

ChangeSet draft(MemoryImage img, Map<String, double> d) =>
    ChangeSet.fromDraft(img, {for (final e in d.entries) e.key: field(e.key).encode(e.value)});

void main() {
  test('reads the whole controller, including the second section', () async {
    final (sim, s, img) = await connect();
    expect(s.phase, LinkPhase.ready);
    expect(s.identity!.firmwareKey, 'H;30');
    expect(s.identity!.serial, 'DEMO4870260314000001');
    expect(img.second, isNotNull);
    expect(img.toHeb(), isNotNull);
    expect(img.valueOf('line_current'), 50);
    expect(s.telemetry!.volts, greaterThan(48));
    expect(s.telemetry!.faultBits, 0);
    expect(Policy.misreads(img), isEmpty);
    expect(Policy.oddSettings(img), isEmpty);
    expect(Nameplate.parse(sim.advertisedName)!.amps, 70);
    await s.close();
  });

  test('a change is live at once, gone after a power cycle, kept after save', () async {
    final (sim, s, img) = await connect();
    final policy = Policy(factory: img);

    var r = await s.apply(draft(img, {'throttle_accel': 64, 'throttle_profile': 1}), policy: policy);
    expect(r.outcome, ApplyOutcome.applied);
    expect(r.wordsWritten, 2);
    expect(sim.ram[0x2F], 64);
    expect(field('throttle_profile').raw(sim.ram[0x1A]!), 1);
    expect(sim.ram[0x1A]! & ~field('throttle_profile').mask, img[0x1A]! & ~field('throttle_profile').mask);
    expect(sim.flash[0x2F], 48, reason: 'nothing is permanent before save');

    sim.powerCycle();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(s.memory.word(0x2F), 48);

    r = await s.apply(draft(s.memory.image(), {'throttle_accel': 64}), policy: policy);
    expect(r.ok, isTrue);
    final saved = await s.save(now: DateTime(2026, 12, 23, 10, 30, 5));
    expect(saved.ok, isTrue, reason: saved.message);
    expect(saved.countAfter, saved.countBefore! + 1);
    expect(sim.flash[0x2F], 64);
    expect(Identity.savedAt(s.memory.image()), DateTime(2026, 12, 23, 10, 30, 5));

    sim.powerCycle();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(s.memory.word(0x2F), 64);
    expect(sim.otherCommands, isEmpty, reason: 'only the save command may ever reach the command register');
    await s.close();
  });

  test('a value that does not read back stops the change and undoes the rest', () async {
    final (sim, s, img) = await connect();
    sim.deafAddrs.add(0x2F);
    final r = await s.apply(draft(img, {'throttle_decel': 80, 'throttle_accel': 64}));
    expect(r.outcome, ApplyOutcome.writeFailed);
    expect(r.reverted, isTrue);
    expect(sim.ram[0x2B], 64, reason: 'the first write was put back');
    expect(sim.ram[0x2F], 48);
    await s.close();
  });

  test('a fault after writing undoes the change', () async {
    final (sim, s, img) = await connect();
    sim.faultOnWrite[0x2D] = 1 << 8;
    final policy = Policy(factory: img);
    final r = await s.apply(draft(img, {'phase_current': 140}), policy: policy);
    expect(r.outcome, ApplyOutcome.faulted);
    expect(r.faults.single.title, 'Phase current overflow');
    expect(r.reverted, isTrue);
    expect(sim.ram[0x2D], 600);
    await s.close();
  });

  test('refuses while the wheel turns, on a fault, or against policy', () async {
    final (sim, s, img) = await connect();
    final policy = Policy(factory: img);

    var r = await s.apply(draft(img, {'line_current': 60}), policy: policy);
    expect(r.outcome, ApplyOutcome.refused, reason: 'above stock with no battery rating');
    expect(sim.writeLog, isEmpty);

    sim.throttle = 1;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(s.telemetry!.moving, isTrue);
    r = await s.apply(draft(img, {'throttle_accel': 64}), policy: policy);
    expect(r.outcome, ApplyOutcome.refused);
    expect((await s.save()).ok, isFalse);
    sim.throttle = 0;
    sim.brake = true;
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(s.telemetry!.moving, isFalse);
    expect((await s.save()).ok, isFalse, reason: 'brake signal is on');
    sim.brake = false;

    sim.faultBits = 1 << 6;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    r = await s.apply(draft(img, {'throttle_accel': 64}), policy: policy);
    expect(r.outcome, ApplyOutcome.refused);
    expect(sim.writeLog, isEmpty);
    await s.close();
  });

  test('every preset applies cleanly and Stock puts everything back', () async {
    final (sim, s, img) = await connect();
    final policy = Policy(
      factory: img,
      bike: const BikeLimits(batteryContinuousA: 65, batteryChargeA: 10, allowAboveStockSpeed: true),
      nameplate: Nameplate.parse(sim.advertisedName),
    );
    expect(policy.hardwareRatingConfirmed, isTrue);
    expect(policy.lineCeiling, 65);
    for (final p in presets.where((p) => p.id != 'stock')) {
      final r = await s.apply(ChangeSet.fromDraft(s.memory.image(), resolvePreset(p, policy).draft), policy: policy);
      expect(r.ok, isTrue, reason: '${p.id}: ${r.message}');
    }
    expect(s.memory.image().valueOf('line_current'), 65);
    expect(s.memory.image().valueOf('boost_line'), 65);
    final back = await s.apply(
        ChangeSet.fromDraft(s.memory.image(), resolvePreset(presets.first, policy).draft), policy: policy);
    expect(back.ok, isTrue, reason: back.message);
    expect(s.memory.image().diff(img, where: (f) => f.editable), isEmpty);
    await s.close();
  });

  test('the write self-test leaves no trace', () async {
    final (sim, s, img) = await connect();
    final r = await s.writeSelfTest();
    expect(r.ok, isTrue, reason: r.message);
    expect(sim.writeLog.length, 2);
    expect(sim.ram[0x2F], img[0x2F]);
    expect(sim.saves, 0);
    await s.close();
  });

  test('going quiet is noticed and recovers', () async {
    final sim = SimulatedController(frameInterval: tick, streamHold: const Duration(milliseconds: 50));
    final s = ControllerSession(sim, config: const SessionConfig.fast());
    await s.start();
    await s.readAll(timeout: const Duration(seconds: 5));
    expect(s.phase, LinkPhase.ready);
    s.pauseTraffic();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(s.fresh, isFalse);
    s.resumeTraffic();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(s.fresh, isTrue);
    await s.close();
  });

  group('firmware', () {
    test('a well-formed image passes inspection and a damaged one does not', () {
      final img = FirmwareImage.demo();
      expect(img.family, McuFamily.f303);
      expect(img.hasFailure, isFalse);
      expect(img.checks.every((c) => c.state == CheckState.pass), isTrue);
      expect(img.blocks.length, 120);

      final bad = Uint8List.fromList(img.bytes);
      bad[0x9000] ^= 0x40;
      final damaged = FirmwareImage.inspect('x.bin', bad);
      expect(damaged.hasFailure, isTrue);
      expect(damaged.transferable, isFalse);
      expect(FirmwareImage.inspect('x.bin', Uint8List(100)).family, McuFamily.unknown);
    });

    test('transfers to the simulator and the controller comes back', () async {
      final (sim, s, _) = await connect();
      final img = FirmwareImage.demo();
      final flasher = FirmwareFlasher(s);
      expect(flasher.blocker(img), isNull);
      final stages = <FlashStage>{};
      final r = await flasher.flash(img, onProgress: (p) => stages.add(p.stage));
      expect(r.ok, isTrue, reason: r.message);
      expect(stages, containsAll([FlashStage.entering, FlashStage.sending, FlashStage.finishing, FlashStage.done]));
      expect(sim.receivedFirmware, img.bytes.sublist(FirmwareImage.appStart, FirmwareImage.tableOffset));
      expect(sim.inBootloader, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(Identity.fromImage(s.memory.image())!.firmwareKey, 'H;31');
      await s.close();
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('is refused on anything that is not the simulator', () async {
      final (sim, s, _) = await connect();
      final wrapped = ControllerSession(_Passthrough(sim), config: const SessionConfig.fast());
      await wrapped.start();
      await wrapped.readAll(timeout: const Duration(seconds: 5));
      final flasher = FirmwareFlasher(wrapped);
      expect(flasher.isSimulated, isFalse);
      expect(hardwareFlashingVerified, isFalse);
      final r = await flasher.flash(FirmwareImage.demo());
      expect(r.ok, isFalse);
      expect(sim.inBootloader, isFalse);
      expect(sim.otherCommands, isEmpty);
      await wrapped.close();
      await s.close();
    });
  });
}

class _Passthrough implements Transport {
  _Passthrough(this.inner);
  final SimulatedController inner;
  @override
  Stream<List<int>> get incoming => inner.incoming;
  @override
  int get maxChunk => 20;
  @override
  Future<void> send(List<int> bytes) => inner.send(bytes);
  @override
  Future<void> close() async {}
}
