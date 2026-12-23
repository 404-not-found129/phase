// Renders the main screens to PNG files in /screenshots using the real
// fonts and the simulated controller. It always rewrites the images and
// never fails on a pixel difference: it is a camera, not a check.

import 'package:fardriver/fardriver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ListView;
import 'package:phase_tuner/core/models.dart';
import 'package:phase_tuner/core/radio.dart';

import 'support.dart';

void main() {
  autoUpdateGoldenFiles = true;
  setUpAll(loadFonts);

  testWidgets('garage, empty', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.shot('01-garage-empty');
    await h.finish();
  });

  testWidgets('updates', (tester) async {
    final h = Harness(tester, updates: FakeUpdates());
    await h.start();
    await h.tab('Service');
    await h.tapText('Updates');
    await h.shot('26-updates-none');
    h.app.setUpdateFeed('192.168.1.20:8080');
    await h.app.updates.auto();
    await h.shot('27-updates-ready');
    await h.back();
    await h.tab('Garage');
    await h.shot('28-garage-update');
    await h.finish();
  });

  testWidgets('garage, live, tune', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    await h.shot('02-garage-connected');

    await h.tab('Live');
    h.app.sim!.throttle = 0.35;
    await h.run(const Duration(seconds: 6));
    h.app.sim!.throttle = 0.9;
    await h.run(const Duration(seconds: 7));
    h.app.sim!.throttle = 0.55;
    await h.run(const Duration(seconds: 5));
    await h.shot('03-live');
    h.app.sim!.throttle = 0;
    h.app.sim!.brake = true;
    await h.run(const Duration(seconds: 12));
    h.app.sim!.brake = false;
    await h.run(const Duration(seconds: 2));

    await h.tab('Tune');
    await h.shot('04-tune-basic');
    await tester.drag(find.byType(ListView).last, const Offset(0, -760));
    await h.settle();
    await h.shot('04b-tune-more');
    await h.tapText('Max');
    await h.shot('05a-how-far');
    await h.tapText('Load Max');
    await h.shot('05-tune-max-selected');
    await h.tapText('Review');
    await h.shot('06-review');
    await h.hold('Hold to apply as a trial');
    await h.run(const Duration(seconds: 2));
    await h.shot('06b-applying');
    await h.run(const Duration(seconds: 28));
    await h.shot('07-applied');
    await h.tapText('Done');
    await h.top();
    await h.shot('08-tune-trial');

    await h.tapText('Advanced');
    await h.shot('09-tune-advanced');
    await h.tapText('Throttle pickup');
    await h.shot('10-field-editor');
    await h.tapText('Done');
    await h.tapText('Power curve');
    await h.shot('11-power-curve');
    await h.finish();
  });

  testWidgets('profiles, service and the rest', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    await h.app.saveProfile('Back field, dry');
    h.app.loadPreset(presets.firstWhere((p) => p.id == 'learner'));
    await h.app.saveProfile('Little cousin');
    h.app.clearDraft();

    await h.tab('Profiles');
    await h.shot('12-profiles');
    await h.tapText('Little cousin');
    await h.shot('13-profile');
    await h.back();

    await h.tab('Service');
    await h.shot('14-service');
    await h.tapText('Bike settings');
    await h.shot('15-bike-settings');
    await h.back();
    await h.tapText('Backups');
    await h.shot('16-backups');
    await h.back();
    await h.tapText('Firmware', last: true);
    await h.tapText('Use the sample file');
    await h.shot('17-firmware');
    await h.finish();
  });

  testWidgets('unlock checks on a controller nobody has confirmed', (tester) async {
    final radio = FakeRadio(hits: [ScanHit('aa', 'SM48V70A_81_CZH;30', -58), ScanHit('bb', 'JBL Flip 6', -71), ScanHit('cc', 'YuanQu-0421', -80)]);
    radio.controllers['aa'] = SimulatedController(frameInterval: const Duration(milliseconds: 28), advertisedName: 'SM48V70A_81_CZH;30');
    final h = Harness(tester, radio: radio);
    await h.start();
    await h.tapText('Add a bike');
    await h.run(const Duration(milliseconds: 600));
    await h.shot('18-add-bike');
    await h.tapText('SM48V70A_81_CZH;30');
    await h.tapText('Tuttio Soleil01');
    await h.shot('29-choose-bike');
    await h.tapText('Connect');
    for (var i = 0; i < 200 && !h.app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(h.app.connected, isTrue, reason: h.app.connMessage);
    await h.run(const Duration(seconds: 1));
    await h.shot('19-garage-locked');
    await h.tab('Tune');
    await h.shot('30-tune-for-this-bike');
    await h.tab('Garage');
    await h.tapText('Unlock tuning', last: true);
    await h.shot('20-unlock');
    await h.finish();
  });

  testWidgets('replacing a tune made with another app', (tester) async {
    const name = 'SM48V70A_81_CZH;30';
    final radio = FakeRadio(hits: [ScanHit('aa', name, -58)]);
    final flash = tunedFlash();
    for (final (id, v) in const [('regen_max', 40.0), ('regen_normal', 18.0), ('boost_release', 0.0)]) {
      final f = field(id);
      flash[f.addr] = f.merge(flash[f.addr]!, f.encode(v));
    }
    final sim = radio.controllers['aa'] = SimulatedController(frameInterval: const Duration(milliseconds: 28), advertisedName: name, flash: flash);
    final h = Harness(tester, radio: radio);
    await h.start();
    await h.tapText('Add a bike');
    await h.run(const Duration(milliseconds: 600));
    await h.tapText(name);
    await h.shot('20b-add-bike-details');
    await h.tapText('Yozma IN10');
    await h.tapText('Connect');
    for (var i = 0; i < 200 && !h.app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(h.app.connected, isTrue, reason: h.app.connMessage);
    await h.run(const Duration(seconds: 1));
    expect(h.app.tuneName, 'As found');
    await h.shot('21-garage-asks');

    await h.tapText('Yes, with another app');
    expect(h.app.bike!.origin, Origin.otherApp);
    await h.shot('22-takeover-locked');

    await h.tapText('Run the checks');
    await h.shot('22b-unlock-checks');
    await h.tapText('All six match the official app');
    await h.tapText('Confirm');
    await h.tapText('Run write test');
    await h.run(const Duration(seconds: 12));
    expect(h.app.canWrite, isTrue);
    await h.tapText('Done');

    await h.tapText('Trail');
    await h.shot('23-takeover-choose');
    await h.tapText('Review and apply');
    await h.hold('Hold to apply as a trial');
    await h.run(const Duration(seconds: 45));
    await h.tapText('Done');
    expect(h.app.trialActive, isTrue);
    await h.shot('24-takeover-save');

    await h.tapText('Save to controller');
    await h.tapText('Save');
    await h.run(const Duration(seconds: 12));
    expect(sim.saves, 1);
    expect(h.app.tuneName, 'Trail');
    await h.shot('25-takeover-done');
    await h.finish();
  });

  testWidgets('overclock', (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.connectDemo();
    await h.tab('Tune');
    await h.shot('31-tune-top');
    await h.tapText('Overclock');
    await h.shot('32-overclock');
    h.app.updateBike((b) => b.limits = b.limits.copyWith(allowFullMotorCurrent: true, allowAboveStockSpeed: true));
    await h.tapText('Medium boost');
    await h.shot('33-overclock-medium');
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await h.shot('34-overclock-end');
    await h.finish();
  });
}
