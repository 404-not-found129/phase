import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fardriver/fardriver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Radio;
import 'package:phase_tuner/core/app_state.dart';
import 'package:phase_tuner/core/models.dart';
import 'package:phase_tuner/core/radio.dart';
import 'package:phase_tuner/core/services.dart';
import 'package:phase_tuner/core/store.dart';
import 'package:phase_tuner/core/updates.dart';
import 'package:phase_tuner/core/version.dart';
import 'package:phase_tuner/main.dart';

bool _fontsLoaded = false;

/// Loads the app's real typefaces so rendered text is not test boxes.
Future<void> loadFonts() async {
  if (_fontsLoaded) return;
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      loader.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  }

  const d = 'assets/fonts';
  await family('Barlow', ['$d/Barlow-Regular.ttf', '$d/Barlow-Medium.ttf', '$d/Barlow-SemiBold.ttf']);
  await family('BarlowCondensed', ['$d/BarlowCondensed-Medium.ttf', '$d/BarlowCondensed-SemiBold.ttf']);
  await family('PlexMono', ['$d/IBMPlexMono-Regular.ttf', '$d/IBMPlexMono-Medium.ttf']);
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    await family('MaterialIcons', ['$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  }
  _fontsLoaded = true;
}

/// A radio that "finds" whatever it is told to and connects each name to a
/// simulated controller.
class FakeRadio implements Radio {
  FakeRadio({this.problem, this.hits = const []});
  String? problem;
  List<ScanHit> hits;
  final Map<String, SimulatedController> controllers = {};

  @override
  Future<String?> prepare() async => problem;

  @override
  Stream<ScanHit> scan() => Stream.fromIterable(hits);

  @override
  Future<Transport> open(String deviceId) async {
    final c = controllers[deviceId];
    if (c == null) throw StateError('Device is out of range');
    return c;
  }
}

class Harness {
  Harness(this.tester, {Radio? radio, UpdatePort? updates})
      : services = NoServices(),
        store = MemoryStore() {
    app = AppState(store: store, services: services, radio: radio ?? NoRadio(), updatePort: updates);
  }

  final WidgetTester tester;
  final NoServices services;
  final MemoryStore store;
  late final AppState app;

  Future<void> start() async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await app.load();
    await tester.pumpWidget(PhaseApp(state: app));
    await tester.pump();
  }

  /// Lets simulated time pass in small steps so timers and frames interleave.
  Future<void> run(Duration d, {Duration step = const Duration(milliseconds: 100)}) async {
    for (var t = Duration.zero; t < d; t += step) {
      await tester.pump(step);
    }
  }

  Future<void> connectDemo({bool unlocked = true}) async {
    final b = app.demoBike()..unlocked = unlocked;
    if (!unlocked) b.crossChecked = false;
    unawaited(app.connect(b));
    for (var i = 0; i < 200 && !app.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(app.connected, isTrue, reason: app.connMessage);
    await run(const Duration(seconds: 1));
  }

  Future<void> settle() => run(const Duration(milliseconds: 600), step: const Duration(milliseconds: 50));

  Future<void> tab(String name) async {
    await tester.tap(find.bySemanticsLabel(name).last);
    await settle();
  }

  /// Scrolls the visible list back to its start.
  Future<void> top() async {
    await tester.drag(find.byType(ListView).last, const Offset(0, 5000));
    await settle();
  }

  Future<void> tapText(String text, {bool last = false}) async {
    final f = find.text(text);
    // Long lists only build what is near the screen, so go and find it.
    if (f.evaluate().isEmpty) {
      await tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).last);
      await settle();
    }
    await tester.ensureVisible(last ? f.last : f.first);
    await tester.pump();
    await tester.tap(last ? f.last : f.first);
    await settle();
  }

  Future<void> hold(String text) async {
    final f = find.text(text);
    await tester.ensureVisible(f);
    await tester.pump();
    final g = await tester.startGesture(tester.getCenter(f));
    await run(const Duration(milliseconds: 1400), step: const Duration(milliseconds: 50));
    await g.up();
    await tester.pump();
  }

  Future<void> back() async {
    await tester.tap(find.byIcon(Icons.arrow_back).last);
    await settle();
  }

  Future<void> shot(String name) async {
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../screenshots/$name.png'));
  }

  Future<void> finish() async {
    unawaited(app.disconnect());
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }
}

/// An update server and installer that answer at once.
class FakeUpdates implements UpdatePort {
  (InstallOutcome, String) answer = (InstallOutcome.installed, '');
  final List<String> installed = [];

  @override
  Future<List<int>> fetch(Uri url) async => utf8.encode(jsonEncode({
        'app': appPackage,
        'build': appBuild + 1,
        'version': '1.2.0',
        'apk': 'phase-${appBuild + 1}.apk',
        'size': 38200000,
        'sha256': 'a' * 64,
        'notes': ['Adds a tune for sand', 'Remembers the last tab you were on'],
      }));

  @override
  Future<String> download(UpdateInfo u, void Function(double) onProgress) async {
    onProgress(1);
    return '/cache/${u.fileName}';
  }

  @override
  Future<(InstallOutcome, String)> install(String path) async {
    installed.add(path);
    return answer;
  }
}

Bike realBike(String name) => Bike(id: newId(), name: name, kind: BikeKind.in10, advertisedName: 'SM48V70A_81_CZH;30');

/// Controller memory as another app might have left it: more current, more
/// speed and a sharper throttle than the simulator's stock values.
Map<int, int> tunedFlash() {
  final w = demoFlash();
  void put(String id, double v) {
    final f = field(id);
    w[f.addr] = f.merge(w[f.addr]!, f.encode(v));
  }

  put('boost_line', 66);
  put('boost_phase', 175);
  put('line_current', 62);
  put('phase_current', 170);
  put('high_speed', 4700);
  put('mid_speed', 3600);
  put('throttle_accel', 128);
  put('throttle_profile', 1);
  put('low_line_ratio', 80);
  return w;
}
