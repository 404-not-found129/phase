import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fardriver/fardriver.dart';
import 'package:flutter/widgets.dart' hide MemoryImage;

import 'models.dart';
import 'radio.dart';
import 'services.dart';
import 'store.dart';
import 'updates.dart';
import 'version.dart';

enum Conn { offline, searching, connecting, reading, ready, failed }

/// The verdict on a settings file offered as a bike's factory tune.
class FactoryFileCheck {
  const FactoryFileCheck({required this.name, this.problem, this.image, this.changes = const [], this.readOnlyDiffs = 0});
  final String name;

  /// Why the file cannot be used, or null when it can.
  final String? problem;

  /// The bike's first read with the file's tunable settings laid over it.
  final MemoryImage? image;

  /// Tunable settings, from the tune found on the bike to the file's value.
  final List<FieldDiff> changes;

  /// Read-only settings that differ. They stay as they are on the bike.
  final int readOnlyDiffs;

  bool get ok => problem == null && image != null;
}

class TracePoint {
  const TracePoint(this.t, this.kw, this.kmh);
  final double t;
  final double kw;
  final double? kmh;
}

/// Everything the screens share: saved data, the live connection, the tune
/// being edited and the operations that touch the controller.
class AppState extends ChangeNotifier {
  AppState({
    required this.store,
    required this.services,
    required this.radio,
    this.sessionConfig = const SessionConfig(),
    this.demoFrameInterval = const Duration(milliseconds: 28),
    this.readTimeout = const Duration(seconds: 25),
    UpdatePort? updatePort,
  }) {
    updates = Updates(
      updatePort ?? NoUpdates(),
      address: () => feedAddress(settings.updateFeed.isEmpty ? builtInFeed : settings.updateFeed),
      busy: () => connected || connecting || working ? 'Disconnect the bike first. Installing closes Phase.' : null,
    )..addListener(notifyListeners);
  }

  /// Newer versions of the app itself.
  late final Updates updates;

  final Store store;
  final Services services;
  final Radio radio;
  final SessionConfig sessionConfig;
  final Duration demoFrameInterval;
  final Duration readTimeout;

  // Time comes from package:clock so tests can drive it.
  DateTime _clock() => clock.now();

  // ---- saved data ---------------------------------------------------------

  final Settings settings = Settings();
  final List<Bike> bikes = [];
  final List<Profile> profiles = [];
  final List<Snapshot> snapshots = [];
  final List<FaultEvent> faultLog = [];
  bool loaded = false;

  Future<void> load() async {
    final j = await store.readJson('state.json');
    if (j != null) {
      settings.load((j['settings'] as Map?)?.cast<String, dynamic>() ?? const {});
      for (final b in (j['bikes'] as List? ?? const [])) {
        bikes.add(Bike.fromJson((b as Map).cast<String, dynamic>()));
      }
      for (final p in (j['profiles'] as List? ?? const [])) {
        try {
          profiles.add(Profile.fromJson((p as Map).cast<String, dynamic>()));
        } on FormatException {
          // A profile this version cannot read is left out rather than guessed at.
        }
      }
      for (final f in (j['faults'] as List? ?? const [])) {
        faultLog.add(FaultEvent.fromJson((f as Map).cast<String, dynamic>()));
      }
    }
    for (final (name, _) in await store.list('backups')) {
      final s = await store.readJson('backups/$name');
      if (s == null) continue;
      try {
        snapshots.add(Snapshot.fromJson(s));
      } catch (_) {}
    }
    snapshots.sort((a, b) => b.time.compareTo(a.time));
    loaded = true;
    notifyListeners();
  }

  Future<void> persist() => store.writeJson('state.json', {
        'settings': settings.toJson(),
        'bikes': [for (final b in bikes) b.toJson()],
        'profiles': [for (final p in profiles) p.toJson()],
        'faults': [for (final f in faultLog.take(200)) f.toJson()],
      });

  void setAdvanced(bool on) {
    settings.advanced = on;
    persist();
    notifyListeners();
  }

  void setMph(bool on) {
    settings.mph = on;
    persist();
    notifyListeners();
  }

  void setAutoUpdate(bool on) {
    settings.autoUpdate = on;
    persist();
    notifyListeners();
  }

  /// Sets where updates come from. False when [typed] cannot be an address.
  bool setUpdateFeed(String typed) {
    final t = typed.trim();
    if (t.isNotEmpty && feedAddress(t) == null) return false;
    settings.updateFeed = t;
    persist();
    updates.reset();
    notifyListeners();
    return true;
  }

  // ---- connection ---------------------------------------------------------

  Conn conn = Conn.offline;
  String? connMessage;
  String? connWarning;
  double readProgress = 0;

  Bike? bike;
  ControllerSession? session;
  SimulatedController? sim;
  MemoryImage? current;
  Identity? identity;

  final ValueNotifier<Telemetry?> live = ValueNotifier(null);
  final List<TracePoint> trace = [];
  final StreamController<String> _notices = StreamController.broadcast();

  /// One-line messages for the user that do not belong to any one screen.
  Stream<String> get notices => _notices.stream;

  int _gen = 0;
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _watch;
  Timer? _progress;
  int _lastFaults = 0;
  final Stopwatch _since = clock.stopwatch();
  double _lastTrace = -1;

  bool get connected => conn == Conn.ready;
  bool get connecting => conn == Conn.searching || conn == Conn.connecting || conn == Conn.reading;

  /// No frames for a moment: the numbers on screen are old.
  bool get stale => connected && !(session?.fresh ?? false);

  Snapshot? snapshotById(String? id) => id == null ? null : snapshots.where((s) => s.id == id).firstOrNull;

  /// The first read of this bike, exactly as its controller held it.
  Snapshot? get firstRead => snapshotById(bike?.stockSnapshotId);

  /// A factory tune supplied from a file, for a bike that was tuned before
  /// Phase saw it.
  Snapshot? get factoryFile => snapshotById(bike?.factorySnapshotId);

  /// The tune every limit and preset is measured from: the factory file when
  /// there is one, otherwise the first read.
  MemoryImage? get stock => (factoryFile ?? firstRead)?.image;

  /// The first read was another app's tune.
  bool get tunedElsewhere => bike?.origin == Origin.otherApp;

  /// The reference is that other app's tune, not anything from the factory.
  bool get referenceIsOldTune => tunedElsewhere && factoryFile == null;

  /// How the reference tune is named: as a label, and inside a sentence.
  String get refName => referenceIsOldTune ? 'Old tune' : 'Stock';
  String get refWord => referenceIsOldTune ? 'the old tune' : 'stock';

  /// The bike still runs, untouched, the tune the other app left on it.
  bool get runningOldTune {
    final img = current, first = firstRead;
    if (!tunedElsewhere || img == null || first == null || trialActive) return false;
    return img.diff(first.image, where: (f) => f.editable).isEmpty;
  }

  /// A short name for what the bike is running now.
  String get tuneName {
    final img = current;
    if (img == null) return '–';
    if (trialActive) return 'Trial, not saved';
    if (runningOldTune) return 'Old tune';
    for (final p in presets) {
      final r = resolve(p);
      if (r == null || !ChangeSet.fromDraft(img, r.draft).isEmpty) continue;
      if (p.id != 'stock') return p.name;
      // Until the rider has said where the first tune came from, it is not called stock.
      return bike?.origin == Origin.unknown ? 'As found' : refName;
    }
    return 'Custom';
  }

  Policy? get policy {
    final s = stock, b = bike;
    if (s == null || b == null) return null;
    return Policy(factory: s, bike: b.limits, nameplate: Nameplate.parse(b.advertisedName));
  }

  SpeedCalibration? get calibration {
    final b = bike, img = current;
    final auto = img == null ? null : SpeedCalibration.fromImage(img);
    final wheel = b?.wheelCircumferenceM ?? auto?.wheelCircumferenceM;
    final red = b?.reduction ?? auto?.reduction;
    if (wheel == null || red == null || red <= 0) return null;
    return SpeedCalibration(wheelCircumferenceM: wheel, reduction: red);
  }

  /// Road speed in the user's unit, or null if the gearing is unknown.
  double? speedFor(double motorRpm) {
    final c = calibration;
    if (c == null) return null;
    final kmh = c.kmh(motorRpm.abs());
    return settings.mph ? kmh * 0.621371 : kmh;
  }

  String get speedUnit => settings.mph ? 'mph' : 'km/h';

  Bike demoBike() {
    final known = bikes.where((b) => b.demo).firstOrNull;
    if (known != null) return known;
    return Bike(
      id: newId(),
      name: 'Demo bike',
      kind: BikeKind.demo,
      advertisedName: 'SM48V70A_DEMO',
      unlocked: true,
      crossChecked: true,
      origin: Origin.factory,
      limits: const BikeLimits(batteryContinuousA: 60, batteryChargeA: 10),
    );
  }

  Future<void> connect(Bike b) async {
    await disconnect();
    final gen = ++_gen;
    bike = b;
    _set(Conn.searching);
    try {
      final Transport t;
      if (b.demo) {
        t = sim = SimulatedController(frameInterval: demoFrameInterval);
      } else {
        final problem = await radio.prepare();
        if (gen != _gen) return;
        if (problem != null) return _fail(problem);
        final hit = await _find(b.advertisedName, const Duration(seconds: 15));
        if (gen != _gen) return;
        if (hit == null) {
          return _fail('Could not find "${b.advertisedName}". Check the bike is switched on and the dongle is plugged in. '
              'The dongle talks to one app at a time, so close the FarDriver app (or any other tuning app) completely first.');
        }
        _set(Conn.connecting);
        t = await radio.open(hit.id);
        if (gen != _gen) {
          await t.close();
          return;
        }
      }
      await _attach(t, gen);
    } catch (e) {
      if (gen == _gen) _fail('The connection failed. ${_plain(e)}');
    }
  }

  /// Connects to a device picked from a scan and, if its controller is new
  /// to the app, saves it as a bike.
  Future<void> connectNew(ScanHit hit, String name, BikeKind kind, {Origin origin = Origin.unknown}) async {
    await disconnect();
    final gen = ++_gen;
    bike = Bike(id: newId(), name: name, kind: kind, advertisedName: hit.name, origin: origin);
    _set(Conn.connecting);
    try {
      final t = await radio.open(hit.id);
      if (gen != _gen) {
        await t.close();
        return;
      }
      await _attach(t, gen);
    } catch (e) {
      if (gen == _gen) _fail('The connection failed. ${_plain(e)}');
    }
  }

  Future<ScanHit?> _find(String name, Duration timeout) async {
    final done = Completer<ScanHit?>();
    final sub = radio.scan().listen((h) {
      if (h.name == name && !done.isCompleted) done.complete(h);
    }, onError: (Object _) {
      if (!done.isCompleted) done.complete(null);
    });
    final timer = Timer(timeout, () {
      if (!done.isCompleted) done.complete(null);
    });
    final hit = await done.future;
    timer.cancel();
    // Not awaited: the returned future adds nothing here, and under a test
    // clock it never completes.
    unawaited(sub.cancel());
    return hit;
  }

  Future<void> _attach(Transport t, int gen) async {
    final s = ControllerSession(t, config: sessionConfig);
    session = s;
    _subs
      ..add(s.phases.listen(_onPhase))
      ..add(s.telemetryStream.listen(_onTelemetry));
    readProgress = 0;
    _set(Conn.reading);
    _progress = Timer.periodic(const Duration(milliseconds: 150), (_) {
      final p = s.memory.progress;
      if (p != readProgress) {
        readProgress = p;
        notifyListeners();
      }
    });
    await s.start();
    final img = await s.readAll(timeout: readTimeout);
    _progress?.cancel();
    if (gen != _gen) return;
    if (img == null || s.identity == null) {
      final why = switch (s.phase) {
        LinkPhase.legacy => 'This controller speaks FarDriver\'s older protocol, which Phase does not support. '
            'Use the official app for this one.',
        LinkPhase.adapterMode => 'The dongle answered, but it is in set-up mode and is not passing data to the controller. '
            'Unplug it, plug it back in and try again.',
        LinkPhase.waiting || LinkPhase.silent => 'The dongle connected but the controller is not answering. '
            'Check the bike is switched on and the dongle is fully seated in the controller\'s 4-pin port.',
        LinkPhase.closed => 'The Bluetooth link dropped while reading.',
        _ => 'The controller started answering but the read did not finish. Move the phone closer and try again.',
      };
      await _teardown();
      return _fail(why);
    }
    await _onRead(img, s.identity!);
  }

  Future<void> _onRead(MemoryImage img, Identity id) async {
    var b = bike!;
    connWarning = null;

    if (!bikes.contains(b)) {
      final known = bikes.where((x) => !x.demo && !b.demo && x.serial.isNotEmpty && x.serial == id.serial).firstOrNull;
      if (known != null) {
        known.advertisedName = b.advertisedName;
        b = bike = known;
      } else {
        bikes.add(b);
      }
    } else if (b.serial.isNotEmpty && b.serial != id.serial) {
      final other = bikes.where((x) => x.serial == id.serial).firstOrNull;
      if (other == null) {
        await _teardown();
        return _fail('The controller that answered (serial ${id.serial}) is not the one saved as "${b.name}". '
            'If it is another bike, add it with "Add a bike".');
      }
      _notices.add('Connected to ${other.name}, which has the same Bluetooth name.');
      b = bike = other;
    }

    if (b.firmwareKey.isNotEmpty && b.firmwareKey != id.firmwareKey && !b.demo) {
      b.unlocked = false;
      b.crossChecked = false;
      _notices.add('The controller\'s firmware has changed, so tuning is locked until it is checked again.');
    }
    b.serial = id.serial;
    b.firmwareKey = id.firmwareKey;
    b.lastSeen = _clock();
    identity = id;
    current = img;

    if (snapshotById(b.stockSnapshotId) == null) {
      final s = await _addSnapshot(b, SnapshotKind.stock, _firstReadLabel(b.origin), img);
      b.stockSnapshotId = s.id;
    }

    final want = b.kind.volts;
    final actual = Nameplate.parse(b.advertisedName)?.volts ?? id.hwVolts.round();
    if (want != null && b.kind.ratingKnown && !b.demo && (actual - want).abs() > 8) {
      connWarning = 'This is a $actual V controller, but a ${b.kind.label} is a $want V bike. '
          'Check you are connected to the right one.';
    }

    _resolveTrial(restarted: !b.demo);
    _lastFaults = 0;
    _since
      ..reset()
      ..start();
    _lastTrace = -1;
    trace.clear();
    _watch = Timer.periodic(const Duration(seconds: 1), (_) => _watchTick());
    _set(Conn.ready);
    await persist();
  }

  /// Drops trial entries that no longer differ from the controller, and
  /// notices when a restart has thrown the whole trial away.
  void _resolveTrial({bool restarted = false}) {
    final b = bike, img = current;
    if (b == null || img == null) return;
    final base = b.trialBaseline;
    if (base == null) return;
    base.removeWhere((id, raw) => fieldById[id] == null || img.rawOf(id) == raw);
    if (base.isEmpty) {
      b.trialBaseline = null;
      if (restarted) _notices.add('The controller restarted, so the trial tune is gone and the saved settings are back.');
    }
  }

  void _watchTick() {
    final s = session, now = current;
    if (s == null || now == null || conn != Conn.ready || s.busy || working) return;
    final img = s.memory.image();
    var changed = img.second != null && now.second == null;
    for (final a in hebAddrs) {
      if (volatileAddrs.contains(a)) continue;
      if (img[a] != now[a]) {
        changed = true;
        break;
      }
    }
    if (!changed) return;
    current = img;
    final id = Identity.fromImage(img);
    final b = bike!;
    if (id != null && id.firmwareKey != b.firmwareKey) {
      identity = id;
      b.firmwareKey = id.firmwareKey;
      if (!b.demo) {
        b.unlocked = false;
        b.crossChecked = false;
      }
    }
    final had = b.trialBaseline != null;
    _resolveTrial(restarted: true);
    _pruneDraft();
    if (had != (b.trialBaseline != null)) persist();
    notifyListeners();
  }

  void _onPhase(LinkPhase p) {
    if (p == LinkPhase.closed && conn == Conn.ready) {
      _teardown().then((_) => _fail('The connection to the bike dropped.'));
    } else if (conn == Conn.ready) {
      notifyListeners();
    }
  }

  void _onTelemetry(Telemetry t) {
    live.value = t;
    final secs = _since.elapsedMicroseconds / 1e6;
    if (secs - _lastTrace >= 0.1) {
      _lastTrace = secs;
      trace.add(TracePoint(secs, t.watts / 1000, speedFor(t.motorRpm)));
      if (trace.length > 300) trace.removeAt(0);
      _logRow(secs, t);
    }
    final rising = t.faultBits & ~_lastFaults;
    _lastFaults = t.faultBits;
    if (rising != 0 && bike != null) {
      faultLog.insert(0, FaultEvent(_clock(), bike!.id, rising));
      if (faultLog.length > 200) faultLog.removeLast();
      persist();
      notifyListeners();
    }
  }

  Future<void> _teardown() async {
    _watch?.cancel();
    _progress?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    await stopLog();
    final s = session;
    session = null;
    sim = null;
    await s?.close();
    live.value = null;
    current = null;
    identity = null;
    draft.clear();
    draftLabel = null;
    draftNotes = const [];
  }

  Future<void> disconnect() async {
    _gen++;
    await _teardown();
    connMessage = null;
    connWarning = null;
    if (conn != Conn.offline) {
      conn = Conn.offline;
      notifyListeners();
    }
  }

  void _set(Conn c) {
    conn = c;
    connMessage = null;
    notifyListeners();
  }

  void _fail(String message) {
    conn = Conn.failed;
    connMessage = message;
    notifyListeners();
  }

  static String _plain(Object e) {
    final t = e.toString();
    final m = RegExp(r'^(?:\w+(?:Exception|Error))(?:\(\w+\))?:?\s*').firstMatch(t);
    final rest = (m == null ? t : t.substring(m.end)).trim();
    return rest.isEmpty ? '' : (rest.endsWith('.') ? rest : '$rest.');
  }

  // ---- bikes --------------------------------------------------------------

  void updateBike(void Function(Bike b) change) {
    final b = bike;
    if (b == null) return;
    change(b);
    _pruneDraft();
    persist();
    notifyListeners();
  }

  Future<void> renameBike(Bike b, String name) async {
    b.name = name;
    await persist();
    notifyListeners();
  }

  Future<void> deleteBike(Bike b) async {
    if (bike == b) await disconnect();
    bikes.remove(b);
    for (final s in snapshots.where((s) => s.bikeId == b.id).toList()) {
      snapshots.remove(s);
      await store.delete('backups/${s.id}.json');
    }
    faultLog.removeWhere((f) => f.bikeId == b.id);
    await persist();
    notifyListeners();
  }

  Future<void> clearFaultLog() async {
    faultLog.clear();
    await persist();
    notifyListeners();
  }

  // ---- where the first tune came from -------------------------------------

  static String _firstReadLabel(Origin o) => o == Origin.otherApp ? 'Old tune, from the other app' : 'Stock tune';

  /// Records whether the first read of this bike was the factory tune or
  /// one made with another app, and names its backup to match.
  Future<void> setOrigin(Origin o) async {
    final b = bike;
    if (b == null) return;
    b.origin = o;
    final first = snapshotById(b.stockSnapshotId);
    if (first != null) {
      first.label = _firstReadLabel(o);
      await store.writeJson('backups/${first.id}.json', first.toJson());
    }
    if (o != Origin.otherApp) await _dropFactoryFile(b);
    _pruneDraft();
    await persist();
    notifyListeners();
  }

  /// Reads a settings file saved before the bike was tuned and decides
  /// whether it can stand in as this bike's factory tune. Only settings
  /// Phase can change are taken from it; everything else stays as the
  /// controller holds it.
  FactoryFileCheck checkFactoryFile(String name, List<int> bytes) {
    final mine = firstRead?.image;
    if (mine == null) return FactoryFileCheck(name: name, problem: 'Connect to the bike first.');
    MemoryImage file;
    try {
      if (bytes.length == MemoryImage.hebLength) {
        file = MemoryImage.fromHeb(bytes);
      } else {
        final j = jsonDecode(utf8.decode(bytes));
        if (j is! Map || j['format'] != 'phase-backup') throw const FormatException();
        file = MemoryImage.fromJson((j['image'] as Map).cast<String, dynamic>());
      }
    } catch (_) {
      return FactoryFileCheck(
          name: name,
          problem: 'Phase cannot read this file. It needs a .heb settings file saved by the FarDriver app, or a backup shared from Phase.');
    }

    String show(String id, double v) => '${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)} ${field(id).unit}'.trim();
    for (final id in const ['hw_line_max', 'hw_phase_max', 'hw_voltage_max', 'rated_voltage', 'pole_pairs']) {
      final a = file.valueOf(id), b = mine.valueOf(id);
      if (a == null || b == null || a == b) continue;
      return FactoryFileCheck(
          name: name,
          problem: 'This file is from a different bike: ${field(id).name.toLowerCase()} is ${show(id, a)} in the file and ${show(id, b)} on this controller.');
    }
    final wrong = Policy.misreads(file, nameplate: Nameplate.parse(bike?.advertisedName));
    if (wrong.isNotEmpty) {
      return FactoryFileCheck(name: name, problem: 'This file does not read like a settings file for this controller. ${wrong.first}');
    }
    for (final (ids, cap) in const [(['line_current', 'boost_line'], 'hw_line_max'), (['phase_current', 'boost_phase'], 'hw_phase_max')]) {
      final top = mine.valueOf(cap) ?? 0;
      for (final id in ids) {
        final v = file.valueOf(id);
        if (top > 0 && v != null && v > top) {
          return FactoryFileCheck(
              name: name,
              problem: '${field(id).name} in this file is ${show(id, v)}, more than this controller is built for (${show(cap, top)}). It is not a factory file for this bike.');
        }
      }
    }

    final words = Map.of(mine.words);
    for (final f in fields) {
      if (!f.editable || !mine.has(f) || !file.has(f)) continue;
      words[f.addr] = f.merge(words[f.addr]!, file.raw(f)!);
    }
    final merged = MemoryImage(words, second: mine.second);
    final changes = mine.diff(merged, where: (f) => f.editable);
    if (changes.isEmpty) {
      return FactoryFileCheck(
          name: name,
          problem: 'This file holds the same tune the bike had when Phase first read it, so it was saved after the bike was tuned.');
    }
    final readOnly = mine.diff(file, where: (f) => !f.editable && !f.volatile && f.kind == FieldKind.setting).length;
    return FactoryFileCheck(name: name, image: merged, changes: changes, readOnlyDiffs: readOnly);
  }

  /// Makes a checked file the reference for limits and presets.
  Future<void> useFactoryFile(FactoryFileCheck check) async {
    final b = bike;
    if (b == null || !check.ok) return;
    await _dropFactoryFile(b);
    final s = await _addSnapshot(b, SnapshotKind.factory, 'Factory tune, from ${check.name}', check.image!);
    b.factorySnapshotId = s.id;
    b.origin = Origin.otherApp;
    _pruneDraft();
    await persist();
    notifyListeners();
  }

  Future<void> clearFactoryFile() async {
    final b = bike;
    if (b == null) return;
    await _dropFactoryFile(b);
    _pruneDraft();
    await persist();
    notifyListeners();
  }

  Future<void> _dropFactoryFile(Bike b) async {
    final old = snapshotById(b.factorySnapshotId);
    b.factorySnapshotId = null;
    if (old == null) return;
    snapshots.remove(old);
    await store.delete('backups/${old.id}.json');
  }

  // ---- unlocking ----------------------------------------------------------

  bool get firmwareVerified => verifiedFirmware.containsKey(bike?.firmwareKey);

  /// Signs that Phase is not reading this controller's memory correctly.
  /// Anything here keeps tuning locked.
  List<String> get misreads {
    final first = firstRead;
    if (first == null) return const [];
    return Policy.misreads(first.image, nameplate: Nameplate.parse(bike?.advertisedName), liveVolts: live.value?.volts);
  }

  /// Settings outside the range Phase works in. They are left alone; they do
  /// not lock anything.
  List<OddSetting> get oddSettings => stock == null ? const [] : Policy.oddSettings(stock!);

  /// Everything needed to work out why a controller reads the way it does,
  /// as a file the rider can pass on.
  List<int> diagnosticReport() {
    final b = bike, first = firstRead, img = current, id = identity;
    return utf8.encode(const JsonEncoder.withIndent(' ').convert({
      'format': 'phase-report',
      'app': appVersion,
      'time': _clock().toIso8601String(),
      'advertisedName': b?.advertisedName,
      'kind': b?.kind.name,
      'origin': b?.origin.name,
      'firmware': id?.firmwareKey,
      'unlocked': b?.unlocked,
      'crossChecked': b?.crossChecked,
      'batteryVolts': live.value?.volts,
      'misreads': misreads,
      'outsideRange': [for (final o in oddSettings) '${o.field.id}: ${o.text} (raw ${o.raw})'],
      'settings': {
        for (final f in fields)
          if (first != null && first.image.has(f) && (f.editable || f.kind == FieldKind.setting))
            f.id: {'name': f.name, 'raw': first.image.raw(f), 'reads': f.formatRaw(first.image.raw(f)!)},
      },
      'firstRead': first?.image.toJson(),
      'now': img?.toJson(),
    }));
  }

  /// What stands between [p] and its full effect on this bike: limits the
  /// rider can lift, each with its own risk.
  ({bool speed, bool motor, bool battery}) gatesFor(Preset p) {
    final pol = policy, b = bike;
    if (pol == null || b == null) return (speed: false, motor: false, battery: false);
    bool reaches(String id) => p.ops.any((o) => o is Ceiling && o.id == id);
    final open = Policy(
      factory: pol.factory,
      nameplate: pol.nameplate,
      bike: b.limits.copyWith(allowAboveStockSpeed: true, allowFullMotorCurrent: true),
    );
    return (
      speed: !b.limits.allowAboveStockSpeed &&
          (p.raisesCurve || (reaches('high_speed') && open.highSpeedCeiling > pol.highSpeedCeiling)),
      motor: reaches('phase_current') && !b.limits.allowFullMotorCurrent && open.phaseCeiling > pol.phaseCeiling,
      battery: reaches('line_current') && b.limits.batteryContinuousA == null && pol.controllerLineMax > pol.stockLine,
    );
  }

  bool get canWrite => connected && (bike?.unlocked ?? false) && policy != null;

  void markCrossChecked() {
    bike?.crossChecked = true;
    persist();
    notifyListeners();
  }

  Future<ApplyResult> runWriteTest() async {
    final s = session;
    if (s == null || !connected) return const ApplyResult(ApplyOutcome.refused, message: 'Not connected.');
    if (misreads.isNotEmpty) {
      return ApplyResult(ApplyOutcome.refused, message: 'Phase is not reading this controller correctly. ${misreads.first}');
    }
    working = true;
    notifyListeners();
    try {
      final r = await s.writeSelfTest();
      if (r.ok) {
        bike!.unlocked = true;
        await persist();
      }
      return r;
    } finally {
      working = false;
      notifyListeners();
    }
  }

  // ---- the tune being edited ---------------------------------------------

  /// Field id to raw value, for every setting that differs from the bike.
  final Map<String, int> draft = {};
  String? draftLabel;
  List<String> draftNotes = const [];
  bool working = false;

  int rawNow(Field f) => draft[f.id] ?? current?.raw(f) ?? 0;
  double valueNow(String id) {
    final f = field(id);
    return f.decode(rawNow(f));
  }

  bool isDrafted(String id) => draft.containsKey(id);

  void _pruneDraft() {
    final img = current;
    if (img == null) {
      draft.clear();
      return;
    }
    draft.removeWhere((id, raw) => fieldById[id] == null || img.rawOf(id) == raw || img.rawOf(id) == null);
    if (draft.isEmpty) {
      draftLabel = null;
      draftNotes = const [];
    }
  }

  void setDraft(String id, int raw, {bool keepLabel = false}) {
    if (current == null) return;
    draft[id] = raw;
    keepDraftConsistent(draft, current!);
    if (!keepLabel) {
      draftLabel = null;
      draftNotes = const [];
    }
    _pruneDraft();
    notifyListeners();
  }

  void setDraftValue(String id, double value) => setDraft(id, field(id).encode(value));

  void setDraftMany(Map<String, int> values, {String? label}) {
    if (current == null) return;
    draft.addAll(values);
    keepDraftConsistent(draft, current!);
    draftLabel = label;
    draftNotes = const [];
    _pruneDraft();
    notifyListeners();
  }

  void resetField(String id) {
    draft.remove(id);
    _pruneDraft();
    notifyListeners();
  }

  void loadDraft(Map<String, int> values, {String? label, List<String> notes = const []}) {
    if (current == null) return;
    draft
      ..clear()
      ..addAll(values);
    draftLabel = label;
    draftNotes = notes;
    _pruneDraft();
    notifyListeners();
  }

  void clearDraft() {
    draft.clear();
    draftLabel = null;
    draftNotes = const [];
    notifyListeners();
  }

  ChangeSet get pending => current == null ? ChangeSet.fromDraft(MemoryImage(const {}), const {}) : ChangeSet.fromDraft(current!, draft);

  List<String> get violations {
    final p = policy, img = current;
    if (p == null || img == null || draft.isEmpty) return const [];
    return p.violations(pending.applyTo(img.words), current: img);
  }

  /// The controller's memory as it would be with the draft applied.
  MemoryImage? get effective {
    final img = current;
    if (img == null) return null;
    return MemoryImage(pending.applyTo(img.words), second: img.second);
  }

  ResolvedPreset? resolve(Preset p) =>
      policy == null ? null : resolvePreset(p, policy!, level: referenceIsOldTune ? "the old tune's level" : 'stock');

  /// Whether [p] is what the bike is running now, or what the draft holds.
  ({bool onBike, bool selected}) presetState(Preset p) {
    final r = resolve(p), img = current, eff = effective;
    if (r == null || img == null || eff == null) return (onBike: false, selected: false);
    final onBike = ChangeSet.fromDraft(img, r.draft).isEmpty;
    final selected = draft.isNotEmpty && ChangeSet.fromDraft(eff, r.draft).isEmpty;
    return (onBike: onBike, selected: selected);
  }

  void loadPreset(Preset p) {
    final r = resolve(p);
    if (r == null) return;
    loadDraft(r.draft, label: p.id == 'stock' ? refName : p.name, notes: r.notes);
  }

  /// Turns a profile into a draft for this bike, clamping anything outside
  /// its limits and saying so.
  ({Map<String, int> draft, List<String> notes}) resolveProfile(Profile p) {
    final img = current, pol = policy, stockImg = stock;
    final out = <String, int>{};
    final notes = <String>[];
    if (img == null || pol == null) return (draft: out, notes: notes);
    for (final e in p.values.entries) {
      final f = fieldById[e.key];
      if (f == null || !f.editable || !img.has(f)) continue;
      final opts = f.edit!.options;
      if (opts != null) {
        final raw = e.value.round();
        if (opts.any((o) => o.raw == raw && o.selectable) || stockImg?.raw(f) == raw) {
          out[f.id] = raw;
        } else {
          notes.add('${f.name}: the profile\'s choice is not offered here, so it is left as it is.');
        }
        continue;
      }
      var v = e.value;
      final raw = f.encode(v);
      final r = pol.rangeFor(f);
      if (r != null && !r.contains(v) && stockImg?.raw(f) != raw) {
        final c = r.clamp(v);
        notes.add('${f.name}: ${f.formatRaw(raw)} is outside this bike\'s limits, using ${f.formatRaw(f.encode(c))}.');
        v = c;
      }
      out[f.id] = f.encode(v);
    }
    keepDraftConsistent(out, img);
    return (draft: out, notes: notes);
  }

  void loadProfile(Profile p) {
    final r = resolveProfile(p);
    loadDraft(r.draft, label: p.name, notes: r.notes);
  }

  void loadSnapshot(Snapshot s) {
    final label = switch (s.kind) {
      SnapshotKind.stock => tunedElsewhere ? 'Old tune' : 'Stock tune',
      SnapshotKind.factory => 'Factory tune',
      _ => 'Backup',
    };
    loadDraft(ChangeSet.draftToMatch(s.image), label: label);
  }

  // ---- writing ------------------------------------------------------------

  bool get trialActive => bike?.trialBaseline?.isNotEmpty ?? false;

  /// Sends the draft to the controller's working memory. Nothing is stored
  /// permanently until [saveTrial].
  Future<ApplyResult> applyDraft({void Function(int done, int total)? onProgress}) async {
    final s = session, b = bike;
    if (s == null || b == null || !canWrite) {
      return const ApplyResult(ApplyOutcome.refused, message: 'Tuning is locked for this controller.');
    }
    final set = pending;
    if (set.isEmpty) return const ApplyResult(ApplyOutcome.nothingToDo);
    working = true;
    notifyListeners();
    try {
      await _addSnapshot(b, SnapshotKind.auto, 'Before ${draftLabel ?? 'changes'}', s.memory.image());
      final r = await s.apply(set, policy: policy, onProgress: onProgress);
      current = s.memory.image();
      if (r.outcome == ApplyOutcome.applied) {
        final base = b.trialBaseline ?? <String, int>{};
        for (final c in set.changes) {
          base.putIfAbsent(c.field.id, () => c.from);
        }
        b.trialBaseline = base;
        draft.clear();
        draftLabel = null;
        draftNotes = const [];
      }
      _resolveTrial();
      await persist();
      return r;
    } finally {
      working = false;
      notifyListeners();
    }
  }

  /// Makes the trial tune permanent.
  Future<SaveResult> saveTrial() async {
    final s = session, b = bike;
    if (s == null || b == null || !canWrite) return const SaveResult(false, 'Tuning is locked for this controller.');
    working = true;
    notifyListeners();
    try {
      final r = await s.save(now: _clock());
      if (r.ok) {
        b.trialBaseline = null;
        current = s.memory.image();
        await persist();
      }
      return r;
    } finally {
      working = false;
      notifyListeners();
    }
  }

  /// Puts back the saved values of everything the trial changed.
  Future<ApplyResult> revertTrial() async {
    final s = session, b = bike;
    final base = b?.trialBaseline;
    if (s == null || b == null || base == null) return const ApplyResult(ApplyOutcome.nothingToDo);
    working = true;
    notifyListeners();
    try {
      final r = await s.apply(ChangeSet.fromDraft(s.memory.image(), Map.of(base)), watchFaults: false);
      current = s.memory.image();
      _resolveTrial();
      _pruneDraft();
      await persist();
      return r;
    } finally {
      working = false;
      notifyListeners();
    }
  }

  // ---- backups ------------------------------------------------------------

  List<Snapshot> snapshotsFor(Bike b) => snapshots.where((s) => s.bikeId == b.id).toList();

  static bool _sameSettings(MemoryImage a, MemoryImage b) {
    for (final addr in hebAddrs) {
      if (volatileAddrs.contains(addr)) continue;
      if (a[addr] != b[addr]) return false;
    }
    return true;
  }

  Future<Snapshot> _addSnapshot(Bike b, SnapshotKind kind, String label, MemoryImage image) async {
    if (kind == SnapshotKind.auto) {
      final latest = snapshots.where((s) => s.bikeId == b.id).firstOrNull;
      if (latest != null && latest.kind == SnapshotKind.auto && _sameSettings(latest.image, image)) return latest;
    }
    final s = Snapshot(id: newId(), bikeId: b.id, time: _clock(), kind: kind, label: label, image: image);
    snapshots.insert(0, s);
    await store.writeJson('backups/${s.id}.json', s.toJson());
    final autos = snapshots.where((x) => x.bikeId == b.id && x.kind == SnapshotKind.auto).toList();
    for (final old in autos.skip(20)) {
      snapshots.remove(old);
      await store.delete('backups/${old.id}.json');
    }
    return s;
  }

  Future<Snapshot?> backupNow(String label) async {
    final b = bike, s = session;
    if (b == null || s == null || !connected) return null;
    final snap = await _addSnapshot(b, SnapshotKind.manual, label, s.memory.image());
    notifyListeners();
    return snap;
  }

  Future<void> deleteSnapshot(Snapshot s) async {
    if (s.kind == SnapshotKind.stock) return;
    for (final b in bikes) {
      if (b.factorySnapshotId == s.id) b.factorySnapshotId = null;
    }
    snapshots.remove(s);
    await store.delete('backups/${s.id}.json');
    _pruneDraft();
    await persist();
    notifyListeners();
  }

  /// The short tag shown beside a backup, or null for an automatic one.
  String? snapshotTag(Snapshot s) => switch (s.kind) {
        SnapshotKind.stock => bikes.where((b) => b.id == s.bikeId).firstOrNull?.origin == Origin.otherApp ? 'Old tune' : 'Stock',
        SnapshotKind.factory => 'Factory',
        SnapshotKind.manual => 'Manual',
        SnapshotKind.auto => null,
      };

  String snapshotFileStem(Snapshot s) => switch (s.kind) {
        SnapshotKind.stock => snapshotTag(s) == 'Old tune' ? 'old-tune' : 'stock',
        SnapshotKind.factory => 'factory',
        _ => 'backup',
      };

  // ---- profiles -----------------------------------------------------------

  Future<Profile?> saveProfile(String name) async {
    final img = effective;
    if (img == null) return null;
    final p = Profile.capture(name, img,
        firmware: bike?.firmwareKey ?? '', model: bike?.advertisedName ?? '', volts: identity?.hwVolts);
    profiles.insert(0, p);
    await persist();
    notifyListeners();
    return p;
  }

  /// Reads a profile file. Throws [FormatException] with a plain message if
  /// the file is not usable.
  Future<Profile> importProfile(List<int> bytes) async {
    final Object? j;
    try {
      j = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw const FormatException('This file is not a Phase profile.');
    }
    if (j is! Map) throw const FormatException('This file is not a Phase profile.');
    final src = Profile.fromJson(j.cast<String, dynamic>());
    final p = Profile(
      id: newId(),
      name: src.name,
      notes: src.notes,
      created: src.created,
      values: src.values,
      sourceFirmware: src.sourceFirmware,
      sourceModel: src.sourceModel,
      sourceVolts: src.sourceVolts,
    );
    profiles.insert(0, p);
    await persist();
    notifyListeners();
    return p;
  }

  Future<void> deleteProfile(Profile p) async {
    profiles.remove(p);
    await persist();
    notifyListeners();
  }

  Future<void> renameProfile(Profile p, String name) async {
    p.name = name;
    await persist();
    notifyListeners();
  }

  // ---- ride logging -------------------------------------------------------

  String? logName;
  final StringBuffer _logBuf = StringBuffer();
  double _logStart = 0;
  int logRows = 0;
  Timer? _logFlush;

  bool get logging => logName != null;
  Duration get logElapsed => Duration(milliseconds: logging ? ((_since.elapsedMicroseconds / 1e6 - _logStart) * 1000).round() : 0);

  void startLog() {
    if (!connected || logging) return;
    final n = _clock();
    String two(int v) => v.toString().padLeft(2, '0');
    logName = 'ride-${n.year}${two(n.month)}${two(n.day)}-${two(n.hour)}${two(n.minute)}${two(n.second)}.csv';
    _logStart = _since.elapsedMicroseconds / 1e6;
    logRows = 0;
    _logBuf
      ..clear()
      ..writeln('time_s,speed_${settings.mph ? 'mph' : 'kmh'},motor_rpm,battery_v,battery_a,power_w,motor_a,throttle,mode,controller_c,motor_c,faults');
    _logFlush = Timer.periodic(const Duration(seconds: 2), (_) => _flushLog());
    notifyListeners();
  }

  void _logRow(double secs, Telemetry t) {
    if (!logging) return;
    String n(double? v, [int d = 1]) => v == null ? '' : v.toStringAsFixed(d);
    _logBuf.writeln([
      (secs - _logStart).toStringAsFixed(2),
      n(speedFor(t.motorRpm)),
      t.motorRpm.round(),
      n(t.volts),
      n(t.amps, 2),
      t.watts.round(),
      n(t.phaseA > t.phaseC ? t.phaseA : t.phaseC),
      t.throttleDepth,
      t.mode,
      n(t.controllerTempC, 0),
      n(t.motorTempC, 0),
      t.faultBits,
    ].join(','));
    logRows++;
  }

  Future<void> _flushLog() async {
    final name = logName;
    if (name == null || _logBuf.isEmpty) return;
    final text = _logBuf.toString();
    _logBuf.clear();
    await store.append('logs/$name', text);
  }

  Future<void> stopLog() async {
    if (!logging) return;
    _logFlush?.cancel();
    await _flushLog();
    logName = null;
    notifyListeners();
  }

  Future<List<RideLogInfo>> listLogs() async {
    final l = [for (final (name, bytes) in await store.list('logs')) RideLogInfo(name, bytes)];
    l.sort((a, b) => b.name.compareTo(a.name));
    return l;
  }

  @override
  void dispose() {
    _gen++;
    _teardown();
    _notices.close();
    live.dispose();
    super.dispose();
  }
}

/// Hands the [AppState] to every screen below it.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
