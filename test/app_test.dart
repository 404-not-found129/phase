import 'dart:async';
import 'dart:convert';

import 'package:fardriver/fardriver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phase_tuner/core/app_state.dart';
import 'package:phase_tuner/core/format.dart';
import 'package:phase_tuner/core/models.dart';
import 'package:phase_tuner/core/radio.dart';
import 'package:phase_tuner/core/updates.dart';

import 'support.dart';

Preset preset(String id) => presets.firstWhere((p) => p.id == id);

void main() {
  setUpAll(loadFonts);

  testWidgets('a preset goes on as a trial, can be saved, and survives a restart', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    expect(app.canWrite, isTrue);
    expect(app.snapshotsFor(app.bike!).single.kind, SnapshotKind.stock);

    app.loadPreset(preset('max'));
    expect(app.pending.length, 4);
    expect(app.violations, isEmpty);

    ApplyResult? r;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 30));
    expect(r, isNotNull, reason: 'apply should have finished');
    expect(r!.outcome, ApplyOutcome.applied, reason: r!.message);
    expect(app.trialActive, isTrue);
    expect(app.draft, isEmpty);
    expect(app.current!.valueOf('line_current'), 60);
    expect(app.sim!.flash[0x19], isNot(app.sim!.ram[0x19]), reason: 'not saved yet');
    expect(app.snapshotsFor(app.bike!).length, 2, reason: 'a backup is taken before the change');

    SaveResult? s;
    unawaited(app.saveTrial().then((x) => s = x));
    await h.run(const Duration(seconds: 6));
    expect(s?.ok, isTrue, reason: s?.message);
    expect(app.trialActive, isFalse);
    expect(app.sim!.flash[0x19], app.sim!.ram[0x19]);

    app.sim!.powerCycle();
    await h.run(const Duration(seconds: 6));
    expect(app.current!.valueOf('line_current'), 60);
    expect(app.sim!.otherCommands, isEmpty);
    await h.finish();
  });

  testWidgets('a trial that is not saved is gone after the bike restarts', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    app.loadPreset(preset('learner'));
    ApplyResult? r;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 60));
    expect(r?.outcome, ApplyOutcome.applied, reason: r?.message);
    expect(app.current!.valueOf('line_current'), 30);
    expect(app.current!.valueOf('boost_line'), 36);
    expect(app.trialActive, isTrue);

    final notices = <String>[];
    final sub = app.notices.listen(notices.add);
    app.sim!.powerCycle();
    await h.run(const Duration(seconds: 6));
    expect(app.current!.valueOf('line_current'), 50);
    expect(app.trialActive, isFalse);
    expect(notices.join(' '), contains('restarted'));
    unawaited(sub.cancel());
    await h.finish();
  });

  testWidgets('revert puts the saved values back without a restart', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    app.setDraftValue('throttle_accel', 96);
    app.setDraft('throttle_profile', 1);
    expect(app.pending.length, 2);
    ApplyResult? r;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 20));
    expect(r?.ok, isTrue, reason: r?.message);
    expect(app.trialActive, isTrue);
    unawaited(app.revertTrial().then((x) => r = x));
    await h.run(const Duration(seconds: 12));
    expect(r?.ok, isTrue, reason: r?.message);
    expect(app.trialActive, isFalse);
    expect(app.current!.diff(app.stock!, where: (f) => f.editable), isEmpty);
    await h.finish();
  });

  testWidgets('limits follow the battery rating and nothing above them is sent', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    expect(app.policy!.lineCeiling, 60);
    app.updateBike((b) => b.limits = const BikeLimits());
    expect(app.policy!.lineCeiling, 50, reason: 'no rating entered: stock is the ceiling');
    app.loadPreset(preset('max'));
    expect(app.effective!.valueOf('line_current'), 50);
    expect(app.draftNotes.join(' '), contains('no battery rating'));

    // A hand-made draft above the ceiling is refused before anything is sent.
    app.clearDraft();
    app.draft['line_current'] = field('line_current').encode(65);
    app.draft['boost_line'] = field('boost_line').encode(65);
    expect(app.violations, isNotEmpty);
    ApplyResult? r;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 3));
    expect(r?.outcome, ApplyOutcome.refused);
    expect(app.sim!.writeLog, isEmpty);
    await h.finish();
  });

  testWidgets('a controller with unconfirmed firmware stays locked until its checks pass', (tester) async {
    final radio = FakeRadio(hits: [ScanHit('aa', 'SM48V70A_81_CZH;30', -58)]);
    radio.controllers['aa'] = SimulatedController(advertisedName: 'SM48V70A_81_CZH;30');
    final h = Harness(tester, radio: radio);
    await h.start();
    final app = h.app;
    unawaited(app.connectNew(radio.hits.single, 'Yozma IN10', BikeKind.in10));
    for (var i = 0; i < 200 && !app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(app.connected, isTrue, reason: app.connMessage);
    expect(app.bikes.single.serial, 'DEMO4870260314000001');
    expect(app.connWarning, isNull);
    expect(app.canWrite, isFalse);
    expect(app.firmwareVerified, isFalse);

    app.loadPreset(preset('street'));
    ApplyResult? r;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 2));
    expect(r?.outcome, ApplyOutcome.refused);
    expect(radio.controllers['aa']!.writeLog, isEmpty);

    expect(app.misreads, isEmpty);
    app.markCrossChecked();
    unawaited(app.runWriteTest().then((x) => r = x));
    await h.run(const Duration(seconds: 12));
    expect(r?.ok, isTrue, reason: r?.message);
    expect(app.canWrite, isTrue);
    expect(radio.controllers['aa']!.saves, 0);

    // Reconnecting finds the same bike by its Bluetooth name and keeps it unlocked.
    unawaited(app.disconnect());
    await h.run(const Duration(seconds: 1));
    radio.controllers['aa'] = SimulatedController(advertisedName: 'SM48V70A_81_CZH;30');
    unawaited(app.connect(app.bikes.single));
    for (var i = 0; i < 200 && !app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(app.connected, isTrue, reason: app.connMessage);
    expect(app.bikes.length, 1);
    expect(app.canWrite, isTrue);
    await h.finish();
  });

  testWidgets('connection problems are reported in plain words', (tester) async {
    final radio = FakeRadio(problem: 'Bluetooth is switched off.');
    final h = Harness(tester, radio: radio);
    await h.start();
    final app = h.app;
    final b = realBike('Yozma IN10');
    app.bikes.add(b);
    unawaited(app.connect(b));
    await h.run(const Duration(seconds: 1));
    expect(app.conn, Conn.failed);
    expect(app.connMessage, 'Bluetooth is switched off.');

    radio.problem = null;
    unawaited(app.connect(b));
    await h.run(const Duration(seconds: 17));
    expect(app.conn, Conn.failed);
    expect(app.connMessage, contains('Could not find'));
    await h.finish();
  });

  testWidgets('profiles round-trip through a file and are clamped to the bike', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    app.loadPreset(preset('max'));
    final p = (await app.saveProfile('Fast one'))!;
    app.clearDraft();
    expect(p.values['line_current'], 60);

    final file = utf8.encode(jsonEncode(p.toJson()));
    await app.deleteProfile(p);
    final back = await app.importProfile(file);
    expect(back.name, 'Fast one');
    expect(back.values, p.values);

    // On a bike with no battery rating the same profile is pulled back to stock current.
    app.updateBike((b) => b.limits = const BikeLimits());
    final r = app.resolveProfile(back);
    expect(field('line_current').decode(r.draft['line_current']!), 50);
    expect(r.notes, isNotEmpty);

    // Read-only fields in a file are ignored outright.
    final j = back.toJson();
    (j['values'] as Map)['low_voltage'] = 20.0;
    final sneaky = await app.importProfile(utf8.encode(jsonEncode(j)));
    expect(sneaky.values.containsKey('low_voltage'), isFalse);
    expect(() => app.importProfile(utf8.encode('{"hello":1}')), throwsFormatException);

    final state = jsonDecode(h.store.files['state.json']!) as Map;
    expect((state['profiles'] as List).length, 2);
    await h.finish();
  });

  testWidgets('saved data is read back on the next start', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    await h.app.saveProfile('Mine');
    await h.app.backupNow('Before the trip');
    await h.finish();

    final again = AppState(store: h.store, services: h.services, radio: NoRadio());
    await again.load();
    expect(again.bikes.single.name, 'Demo bike');
    expect(again.profiles.single.name, 'Mine');
    expect(again.snapshots.map((s) => s.kind), containsAll([SnapshotKind.stock, SnapshotKind.manual]));
    expect(again.snapshots.first.image.toHeb()!.length, 696);
    again.dispose();
  });

  testWidgets('a ride can be recorded to a spreadsheet file', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    app.startLog();
    app.sim!.throttle = 0.8;
    await h.run(const Duration(seconds: 5));
    unawaited(app.stopLog());
    await h.run(const Duration(seconds: 1));
    final logs = await app.listLogs();
    final text = h.store.files['logs/${logs.single.name}']!;
    final lines = const LineSplitter().convert(text);
    expect(lines.first, startsWith('time_s,speed_kmh,motor_rpm'));
    expect(lines.length, greaterThan(20));
    expect(double.parse(lines.last.split(',')[5]), greaterThan(500), reason: 'power column');
    app.sim!.throttle = 0;
    await h.finish();
  });

  testWidgets('a fault shows on the Live tab and lands in the history', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    await h.tab('Live');
    h.app.sim!.faultBits = 1 << 7;
    await h.run(const Duration(seconds: 1));
    expect(find.textContaining('Controller too hot'), findsOneWidget);
    expect(h.app.faultLog.single.bits, 1 << 7);
    h.app.sim!.faultBits = 0;
    await h.run(const Duration(seconds: 1));
    expect(find.textContaining('Controller too hot'), findsNothing);
    await h.finish();
  });

  testWidgets('a bike tuned with another app: old tune kept, replaced by a Phase tune, and restorable', (tester) async {
    const name = 'SM48V70A_81_CZH;30';
    final radio = FakeRadio(hits: [ScanHit('aa', name, -58)]);
    final sim = radio.controllers['aa'] = SimulatedController(advertisedName: name, flash: tunedFlash());
    final h = Harness(tester, radio: radio);
    await h.start();
    final app = h.app;
    unawaited(app.connectNew(radio.hits.single, 'Yozma IN10', BikeKind.in10));
    for (var i = 0; i < 200 && !app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(app.connected, isTrue, reason: app.connMessage);

    // Until told otherwise the first read is filed as stock; saying it was
    // tuned elsewhere renames the backup and changes how it is spoken of.
    expect(app.bike!.origin, Origin.unknown);
    expect(app.firstRead!.label, 'Stock tune');
    unawaited(app.setOrigin(Origin.otherApp));
    await h.run(const Duration(milliseconds: 300));
    expect(app.firstRead!.label, 'Old tune, from the other app');
    expect(app.firstRead!.kind, SnapshotKind.stock);
    expect(app.referenceIsOldTune, isTrue);
    expect(app.refName, 'Old tune');
    expect(app.runningOldTune, isTrue);
    expect(app.tuneName, 'Old tune');
    expect(app.misreads, isEmpty);

    ApplyResult? r;
    app.markCrossChecked();
    unawaited(app.runWriteTest().then((x) => r = x));
    await h.run(const Duration(seconds: 12));
    expect(r?.ok, isTrue, reason: r?.message);
    expect(app.canWrite, isTrue);

    // With no factory values to go on, nothing goes above what the bike ran.
    final max = app.resolve(preset('max'))!;
    expect(field('line_current').decode(max.draft['line_current']!), 62);
    expect(max.notes.join(' '), contains("the old tune's level"));
    final learner = app.resolve(preset('learner'))!;
    expect(field('line_current').decode(learner.draft['line_current']!), 37);

    // A preset is a whole tune: it names every setting Phase can change.
    final editable = fields.where((f) => f.editable && app.current!.has(f)).map((f) => f.id).toSet();
    expect(learner.draft.keys.toSet(), editable);

    app.loadPreset(preset('learner'));
    expect(app.pending.isEmpty, isFalse);
    expect(app.violations, isEmpty);
    r = null;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 60));
    expect(r?.outcome, ApplyOutcome.applied, reason: r?.message);
    expect(app.trialActive, isTrue);
    expect(sim.saves, 0);
    expect(sim.flash[field('line_current').addr], tunedFlash()[field('line_current').addr], reason: 'nothing permanent before Save');

    SaveResult? saved;
    unawaited(app.saveTrial().then((x) => saved = x));
    await h.run(const Duration(seconds: 12));
    expect(saved?.ok, isTrue, reason: saved?.message);
    expect(sim.saves, 1);
    expect(app.trialActive, isFalse);
    expect(app.runningOldTune, isFalse);
    expect(app.tuneName, 'Learner');
    final stored = MemoryImage(sim.flash);
    expect(stored.valueOf('line_current'), 37);
    expect(stored.rawOf('throttle_profile'), 0);

    // The old tune is still on the phone, untouched, and goes back on whole.
    final old = MemoryImage(tunedFlash());
    expect(app.firstRead!.image.diff(old, where: (f) => f.editable), isEmpty);
    app.loadPreset(preset('stock'));
    expect(app.draftLabel, 'Old tune');
    r = null;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 60));
    expect(r?.outcome, ApplyOutcome.applied, reason: r?.message);
    expect(app.current!.diff(old, where: (f) => f.editable), isEmpty);
    await h.finish();
  });

  testWidgets('a settings file from before the tune becomes the factory reference', (tester) async {
    const name = 'SM48V70A_81_CZH;30';
    final radio = FakeRadio(hits: [ScanHit('aa', name, -58)]);
    radio.controllers['aa'] = SimulatedController(advertisedName: name, flash: tunedFlash());
    final h = Harness(tester, radio: radio);
    await h.start();
    final app = h.app;
    unawaited(app.connectNew(radio.hits.single, 'Yozma IN10', BikeKind.in10, origin: Origin.otherApp));
    for (var i = 0; i < 200 && !app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(app.connected, isTrue, reason: app.connMessage);
    expect(app.firstRead!.label, 'Old tune, from the other app');
    expect(app.policy!.lineCeiling, 62);

    List<int> heb(Map<int, int> words) => MemoryImage(words, second: List.filled(secondSectionWords, 0)).toHeb()!;

    // Not a settings file at all.
    expect(app.checkFactoryFile('notes.txt', utf8.encode('hello')).problem, contains('cannot read'));

    // A file saved after the tune is the old tune again.
    expect(app.checkFactoryFile('late.heb', heb(tunedFlash())).problem, contains('after the bike was tuned'));

    // A file from a controller with a different rating is somebody else's.
    final other = demoFlash();
    final hw = field('hw_line_max');
    other[hw.addr] = hw.merge(other[hw.addr]!, hw.encode(120));
    expect(app.checkFactoryFile('other.heb', heb(other)).problem, contains('different bike'));

    final check = app.checkFactoryFile('before.heb', heb(demoFlash()));
    expect(check.ok, isTrue, reason: check.problem);
    expect(check.changes.map((c) => c.field.id), containsAll(['line_current', 'phase_current', 'throttle_accel', 'high_speed']));
    unawaited(app.useFactoryFile(check));
    await h.run(const Duration(milliseconds: 300));

    expect(app.referenceIsOldTune, isFalse);
    expect(app.refName, 'Stock');
    expect(app.stock!.valueOf('line_current'), 50);
    expect(app.policy!.lineCeiling, 50, reason: 'no battery rating, so the factory value is the cap');
    expect(app.firstRead!.image.valueOf('line_current'), 62, reason: 'the old tune itself is not rewritten');
    expect(app.runningOldTune, isTrue);
    final stock = app.resolve(preset('stock'))!;
    expect(field('line_current').decode(stock.draft['line_current']!), 50);
    expect(field('throttle_accel').decode(stock.draft['throttle_accel']!), 48);
    // Only tunable settings come from the file; identity stays the bike's own.
    expect(app.stock!.rawOf('hw_line_max'), app.firstRead!.image.rawOf('hw_line_max'));

    // It survives a restart of the app.
    final again = AppState(store: h.store, services: h.services, radio: radio);
    await again.load();
    expect(again.bikes.single.origin, Origin.otherApp);
    expect(again.snapshotById(again.bikes.single.factorySnapshotId)?.kind, SnapshotKind.factory);

    unawaited(app.clearFactoryFile());
    await h.run(const Duration(milliseconds: 300));
    expect(app.referenceIsOldTune, isTrue);
    expect(app.policy!.lineCeiling, 62);
    await h.finish();
  });

  testWidgets('settings another app left outside Phase\'s range do not lock the bike', (tester) async {
    const name = 'SM48V70A_81_CZH;30';
    final flash = tunedFlash();
    void put(String id, double v) {
      final f = field(id);
      flash[f.addr] = f.merge(flash[f.addr]!, f.encode(v));
    }

    put('regen_max', 40);
    put('regen_normal', 18);
    put('boost_release', 0);
    final radio = FakeRadio(hits: [ScanHit('aa', name, -58)]);
    final sim = radio.controllers['aa'] = SimulatedController(advertisedName: name, flash: flash);
    final h = Harness(tester, radio: radio);
    await h.start();
    final app = h.app;
    unawaited(app.connectNew(radio.hits.single, 'Yozma IN10', BikeKind.in10, origin: Origin.otherApp));
    for (var i = 0; i < 200 && !app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(app.connected, isTrue, reason: app.connMessage);
    expect(app.misreads, isEmpty);
    expect(app.oddSettings.map((o) => o.field.id), containsAll(['regen_max', 'regen_normal', 'boost_release']));

    ApplyResult? r;
    app.markCrossChecked();
    unawaited(app.runWriteTest().then((x) => r = x));
    await h.run(const Duration(seconds: 12));
    expect(r?.ok, isTrue, reason: r?.message);

    app.loadPreset(preset('learner'));
    expect(app.violations, isEmpty);
    r = null;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 60));
    expect(r?.outcome, ApplyOutcome.applied, reason: r?.message);
    final ram = MemoryImage(sim.ram);
    expect(ram.valueOf('line_current'), 37);
    expect(ram.valueOf('regen_max'), 40, reason: 'left exactly as found');
    expect(ram.valueOf('regen_normal'), 18);
    await h.finish();
  });

  testWidgets('a controller Phase misreads stays locked and can be reported', (tester) async {
    const name = 'SM48V70A_81_CZH;30';
    final flash = demoFlash();
    final rv = field('rated_voltage');
    flash[rv.addr] = rv.merge(flash[rv.addr]!, 3000); // 300 V on a 48 V controller
    final radio = FakeRadio(hits: [ScanHit('aa', name, -58)]);
    final sim = radio.controllers['aa'] = SimulatedController(advertisedName: name, flash: flash);
    final h = Harness(tester, radio: radio);
    await h.start();
    final app = h.app;
    unawaited(app.connectNew(radio.hits.single, 'Yozma IN10', BikeKind.in10));
    for (var i = 0; i < 200 && !app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(app.connected, isTrue, reason: app.connMessage);
    expect(app.misreads, isNotEmpty);

    ApplyResult? r;
    app.markCrossChecked();
    unawaited(app.runWriteTest().then((x) => r = x));
    await h.run(const Duration(seconds: 3));
    expect(r?.outcome, ApplyOutcome.refused);
    expect(app.canWrite, isFalse);
    expect(sim.writeLog, isEmpty);

    final report = jsonDecode(utf8.decode(app.diagnosticReport())) as Map<String, dynamic>;
    expect(report['format'], 'phase-report');
    expect(report['firmware'], 'H;30');
    expect((report['misreads'] as List).join(' '), contains('300 V'));
    expect(((report['firstRead'] as Map)['words'] as Map).length, greaterThan(150));
    await h.finish();
  });

  testWidgets('torque and speed presets ask before lifting a limit', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    double want(String presetId, String id) => field(id).decode(app.resolve(preset(presetId))!.draft[id]!);

    // The demo bike has a battery rating but neither opt-in.
    expect(app.gatesFor(preset('torque')), (speed: false, motor: true, battery: false));
    expect(app.gatesFor(preset('speed')), (speed: true, motor: false, battery: false));
    expect(app.gatesFor(preset('max')), (speed: true, motor: true, battery: false));
    expect(app.gatesFor(preset('street')), (speed: false, motor: false, battery: false));
    expect(want('torque', 'phase_current'), 160);
    expect(want('speed', 'high_speed'), 4300);

    app.updateBike((b) => b.limits = b.limits.copyWith(allowFullMotorCurrent: true));
    expect(want('torque', 'phase_current'), 180, reason: 'the controller rating');
    expect(want('torque', 'line_current'), 60, reason: 'the battery rating');
    expect(want('torque', 'high_speed'), 4300);
    expect(app.gatesFor(preset('torque')).motor, isFalse);

    app.updateBike((b) => b.limits = b.limits.copyWith(allowAboveStockSpeed: true));
    expect(want('speed', 'high_speed'), 5000, reason: 'the speed limiter');
    expect(want('speed', 'phase_current'), 150);
    expect(want('max', 'high_speed'), 5000);
    expect(want('max', 'phase_current'), 180);

    app.loadPreset(preset('max'));
    expect(app.violations, isEmpty);
    ApplyResult? r;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 60));
    expect(r?.outcome, ApplyOutcome.applied, reason: r?.message);
    expect(app.current!.valueOf('phase_current'), 180);
    expect(app.current!.valueOf('high_speed'), 5000);
    await h.finish();
  });

  testWidgets('overclock asks, says what it raises, and applies cleanly', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    final curve = [for (final r in curveRpms) powerCurveId(r)];
    double held(String id) => app.current!.valueOf(id)!;
    final before = {for (final id in curve) id: held(id)};

    await h.tab('Tune');
    await h.tapText('Overclock');
    await h.tapText('Load the Overclock tune');
    expect(find.text('How far should Overclock go?'), findsOneWidget);
    expect(find.textContaining('raising the power curve pushes it harder'), findsOneWidget);
    await h.tapText('Cancel');
    expect(app.pending.length, 0);
    expect(app.bike!.limits.allowAboveStockSpeed, isFalse);

    app.updateBike((b) => b.limits = b.limits.copyWith(allowFullMotorCurrent: true, allowAboveStockSpeed: true));
    app.loadPreset(preset('overclock'));
    expect(app.violations, isEmpty);
    ApplyResult? r;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 90));
    expect(r?.outcome, ApplyOutcome.applied, reason: r?.message);
    expect(held('phase_current'), 180);
    expect(held('low_phase_ratio'), 100);
    expect(curve.where((id) => held(id) > before[id]!), isNotEmpty);
    expect(curve.where((id) => held(id) < before[id]!), isEmpty);
    await h.finish();
  });

  testWidgets('every new tune applies to the simulated bike', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    app.updateBike((b) => b.limits = b.limits.copyWith(allowFullMotorCurrent: true, allowAboveStockSpeed: true));
    for (final id in ['wheelie', 'hill', 'race', 'three', 'wet', 'range', 'home', 'half', 'yard', 'pit', 'enduro', 'mx', 'sand']) {
      app.loadPreset(preset(id));
      expect(app.violations, isEmpty, reason: id);
      ApplyResult? r;
      unawaited(app.applyDraft().then((x) => r = x));
      await h.run(const Duration(seconds: 90));
      expect(r?.outcome, ApplyOutcome.applied, reason: '$id: ${r?.message}');
      expect(app.presetState(preset(id)).onBike, isTrue, reason: id);
    }
    await h.finish();
  });

  testWidgets('an update never installs while a bike is connected', (tester) async {
    final port = FakeUpdates();
    final h = Harness(tester, updates: port);
    await h.start();
    final app = h.app;
    expect(app.setUpdateFeed('not an address'), isFalse);
    expect(app.setUpdateFeed('someone/phase'), isTrue);
    await app.updates.auto();
    await tester.pump();
    expect(find.text('Phase 1.2.0 is ready'), findsOneWidget);

    await h.connectDemo();
    expect(find.text('Phase 1.2.0 is ready'), findsNothing);
    await app.updates.install();
    expect(port.installed, isEmpty);
    expect(app.updates.problem, contains('Disconnect the bike'));

    unawaited(app.disconnect());
    await h.run(const Duration(seconds: 1));
    port.answer = (InstallOutcome.cancelled, '');
    await h.tapText('Update');
    expect(port.installed, hasLength(1));
    expect(app.updates.problem, 'The update was cancelled.');
    await h.finish();
  });

  test('every bike\'s picks are real tunes, listed once', () {
    final ids = presets.map((p) => p.id).toSet();
    for (final k in BikeKind.values) {
      expect(ids.containsAll(k.picks), isTrue, reason: k.label);
      expect(k.picks.toSet(), hasLength(k.picks.length), reason: k.label);
    }
    expect(BikeKind.choices, isNot(contains(BikeKind.demo)));
    expect(BikeKind.choices.last, BikeKind.other);
    // A name saved by a newer version must not stop an older one from loading.
    expect(Bike.fromJson(realBike('x').toJson()..['kind'] = 'something new').kind, BikeKind.other);
  });

  testWidgets('a Tuttio is added by choosing it, and sees its own tunes first', (tester) async {
    const name = 'SM48V70A_81_CZH;30';
    final radio = FakeRadio(hits: [ScanHit('aa', name, -58)]);
    radio.controllers['aa'] = SimulatedController(advertisedName: name);
    final h = Harness(tester, radio: radio);
    await h.start();
    await h.tapText('Add a bike');
    await h.tapText(name);
    // The controller is the same as a Yozma's, so nothing is assumed.
    expect(find.text('Choose your bike to connect'), findsOneWidget);
    await h.tapText('Choose your bike to connect');
    expect(h.app.connecting, isFalse);
    await h.tapText('Tuttio Soleil01');
    await h.tapText('No, it is stock');
    await h.tapText('Connect');
    for (var i = 0; i < 200 && !h.app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(h.app.connected, isTrue, reason: h.app.connMessage);
    expect(h.app.bike!.kind, BikeKind.soleil01);
    expect(h.app.bike!.name, 'Tuttio Soleil01');
    expect(h.app.connWarning, isNull);
    await h.settle();
    await h.tab('Tune');
    expect(find.text('PICKED FOR THE TUTTIO SOLEIL01').evaluate().length + find.text('Picked for the Tuttio Soleil01').evaluate().length, 1);
    expect(find.text('Pit bike'), findsOneWidget);
    await h.finish();
  });

  testWidgets('the overclock screen raises power and nothing else', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    final app = h.app;
    double drafted(String id) => app.valueNow(id);
    // A throttle set by hand must survive.
    app.setDraftValue('throttle_accel', 40);
    ApplyResult? r;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 20));
    expect(r?.outcome, ApplyOutcome.applied, reason: r?.message);

    await h.tab('Tune');
    await h.tapText('Overclock');
    await h.tapText('Big boost');
    expect(drafted('phase_current'), 160, reason: 'boost level: the controller rating is still locked');
    expect(drafted('line_current'), 60, reason: 'the battery rating');
    expect(drafted('high_speed'), 4300);
    expect(app.draftLabel, 'Overclock');

    // Three boosts, each more than the last.
    double at(OverclockLevel l, String id) => field(id).decode(Overclock(app.policy!).level(l)[id]!);
    for (final id in ['phase_current', 'line_current']) {
      expect(at(OverclockLevel.small, id), greaterThan(at(OverclockLevel.none, id)));
      expect(at(OverclockLevel.medium, id), greaterThan(at(OverclockLevel.small, id)));
      expect(at(OverclockLevel.big, id), greaterThan(at(OverclockLevel.medium, id)));
    }

    // Saying no lifts nothing; saying yes makes the chosen step use the room.
    await h.tapText('Unlock up to 180 A');
    await h.tapText('Cancel');
    expect(app.bike!.limits.allowFullMotorCurrent, isFalse);
    expect(drafted('phase_current'), 160);
    await h.tapText('Unlock up to 180 A');
    await h.tapText('Allow');
    expect(drafted('phase_current'), 180);
    await h.tapText('Unlock up to ${fmtInt(5000)} RPM');
    expect(find.textContaining('raising the power curve pushes it harder'), findsOneWidget);
    await h.tapText('Allow');
    expect(drafted('high_speed'), 5000);
    expect(app.violations, isEmpty);

    await h.top();
    await h.tapText('Small boost');
    expect(drafted('phase_current'), inExclusiveRange(150, 180));
    await h.tapText('Big boost');
    expect(app.pending.changes.map((c) => c.field.id).toSet().difference(Overclock.fieldIds), isEmpty);
    r = null;
    unawaited(app.applyDraft().then((x) => r = x));
    await h.run(const Duration(seconds: 90));
    expect(r?.outcome, ApplyOutcome.applied, reason: r?.message);
    expect(app.current!.valueOf('phase_current'), 180);
    expect(app.current!.valueOf('throttle_accel'), 40);
    await h.top();
    await h.tapText('Back to stock');
    expect(drafted('phase_current'), 150);
    expect(drafted('throttle_accel'), 40);
    await h.finish();
  });
}
