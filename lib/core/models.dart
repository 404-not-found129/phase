import 'package:clock/clock.dart';
import 'package:fardriver/fardriver.dart';

int _seq = 0;
String newId() => '${clock.now().microsecondsSinceEpoch.toRadixString(36)}${(_seq++ % 36).toRadixString(36)}';

/// What kind of bike a record describes. It decides which ready-made tunes are
/// put first, and gives a voltage to check the controller against. Limits
/// never come from here: those are always read from the bike itself.
///
/// Only bikes sold with a FarDriver controller belong in this list.
enum BikeKind {
  in10('Yozma IN10', 48, picks: ['pit', 'yard', 'wheelie', 'race']),
  in10pro('Yozma IN10 Pro', 60, picks: ['pit', 'mx', 'wheelie', 'race']),
  soleil01('Tuttio Soleil01', 48, picks: ['pit', 'yard', 'hill', 'wheelie']),
  villain('Heybike Villain', 52, ratingKnown: false, picks: ['pit', 'mx', 'hill', 'wheelie']),
  xepros('Arctic Leopard XE Pro S', 72, ratingKnown: false, picks: ['half', 'enduro', 'mx', 'sand']),
  other('Other bike', null),
  demo('Demo bike', 48);

  const BikeKind(this.label, this.volts, {this.ratingKnown = true, this.picks = const []});
  final String label;

  /// Nominal battery voltage.
  final int? volts;

  /// The controller is known to be rated for that same voltage. When it is
  /// not, a different rating is no sign of a mix-up.
  final bool ratingKnown;

  /// Preset ids that suit this type of bike, best first. Chosen from what the
  /// bike is built for, not from riding one.
  final List<String> picks;

  /// The kinds a rider can choose.
  static final List<BikeKind> choices = [for (final k in values) if (k != demo) k];
}

/// Where the settings found on a bike at its first read came from.
enum Origin {
  /// Not asked yet.
  unknown,

  /// The bike had never been tuned: what was read is the factory tune.
  factory,

  /// The bike had already been changed with another app, so what was read
  /// is that tune and the factory values are no longer on the controller.
  otherApp,
}

class Bike {
  Bike({
    required this.id,
    required this.name,
    required this.kind,
    this.advertisedName = '',
    this.serial = '',
    this.firmwareKey = '',
    this.unlocked = false,
    this.crossChecked = false,
    this.limits = const BikeLimits(),
    this.stockSnapshotId,
    this.origin = Origin.unknown,
    this.factorySnapshotId,
    this.trialBaseline,
    this.lastSeen,
    this.wheelCircumferenceM,
    this.reduction,
    this.polePairs,
  });

  final String id;
  String name;
  BikeKind kind;

  /// The Bluetooth name the dongle advertises. The radio address changes at
  /// every power-up, so this is what a saved bike is found by.
  String advertisedName;
  String serial;
  String firmwareKey;

  /// Tuning has been unlocked for this controller: its stock tune is backed
  /// up, its values looked sane and a write test passed.
  bool unlocked;
  bool crossChecked;
  BikeLimits limits;
  String? stockSnapshotId;

  /// Whether the first read was the factory tune or somebody else's.
  Origin origin;

  /// A factory tune supplied from a file, for a bike whose own first read
  /// was already tuned. When set, limits and presets are measured from it.
  String? factorySnapshotId;

  /// Saved values of every setting that a trial tune has changed. Null when
  /// the controller is running what is stored in it.
  Map<String, int>? trialBaseline;
  DateTime? lastSeen;

  /// Optional overrides for the speed readout.
  double? wheelCircumferenceM;
  double? reduction;
  int? polePairs;

  bool get demo => kind == BikeKind.demo;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'advertisedName': advertisedName,
        'serial': serial,
        'firmwareKey': firmwareKey,
        'unlocked': unlocked,
        'crossChecked': crossChecked,
        'limits': limits.toJson(),
        'stockSnapshotId': stockSnapshotId,
        'origin': origin.name,
        'factorySnapshotId': factorySnapshotId,
        'trialBaseline': trialBaseline,
        'lastSeen': lastSeen?.toIso8601String(),
        'wheelCircumferenceM': wheelCircumferenceM,
        'reduction': reduction,
        'polePairs': polePairs,
      };

  static Bike fromJson(Map<String, dynamic> j) => Bike(
        id: j['id'] as String,
        name: j['name'] as String,
        kind: BikeKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => BikeKind.other),
        advertisedName: j['advertisedName'] as String? ?? '',
        serial: j['serial'] as String? ?? '',
        firmwareKey: j['firmwareKey'] as String? ?? '',
        unlocked: j['unlocked'] as bool? ?? false,
        crossChecked: j['crossChecked'] as bool? ?? false,
        limits: BikeLimits.fromJson((j['limits'] as Map?)?.cast<String, dynamic>() ?? const {}),
        stockSnapshotId: j['stockSnapshotId'] as String?,
        origin: Origin.values.firstWhere((o) => o.name == j['origin'], orElse: () => Origin.unknown),
        factorySnapshotId: j['factorySnapshotId'] as String?,
        trialBaseline: (j['trialBaseline'] as Map?)?.map((k, v) => MapEntry(k as String, (v as num).toInt())),
        lastSeen: j['lastSeen'] == null ? null : DateTime.tryParse(j['lastSeen'] as String),
        wheelCircumferenceM: (j['wheelCircumferenceM'] as num?)?.toDouble(),
        reduction: (j['reduction'] as num?)?.toDouble(),
        polePairs: (j['polePairs'] as num?)?.toInt(),
      );
}

enum SnapshotKind {
  /// The first read of a bike. Kept for as long as the bike is.
  stock('Stock'),
  auto('Automatic'),
  manual('Manual'),

  /// Factory values brought in from a file.
  factory('Factory file');

  const SnapshotKind(this.label);
  final String label;
}

/// A full copy of a controller's memory at one moment.
class Snapshot {
  Snapshot({required this.id, required this.bikeId, required this.time, required this.kind, required this.label, required this.image});
  final String id;
  final String bikeId;
  final DateTime time;
  final SnapshotKind kind;
  String label;
  final MemoryImage image;

  Map<String, dynamic> toJson() => {
        'format': 'phase-backup',
        'version': 1,
        'id': id,
        'bikeId': bikeId,
        'time': time.toIso8601String(),
        'kind': kind.name,
        'label': label,
        'image': image.toJson(),
      };

  static Snapshot fromJson(Map<String, dynamic> j) => Snapshot(
        id: j['id'] as String,
        bikeId: j['bikeId'] as String,
        time: DateTime.parse(j['time'] as String),
        kind: SnapshotKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => SnapshotKind.manual),
        label: j['label'] as String? ?? '',
        image: MemoryImage.fromJson((j['image'] as Map).cast<String, dynamic>()),
      );
}

/// A saved tune. Values are stored in display units by field id, so a
/// profile can be offered to a different controller and re-checked there.
class Profile {
  Profile({
    required this.id,
    required this.name,
    required this.created,
    required this.values,
    this.notes = '',
    this.sourceFirmware = '',
    this.sourceModel = '',
    this.sourceVolts,
  });

  final String id;
  String name;
  String notes;
  final DateTime created;
  final Map<String, double> values;
  final String sourceFirmware;
  final String sourceModel;
  final double? sourceVolts;

  Map<String, dynamic> toJson() => {
        'format': 'phase-profile',
        'version': 1,
        'id': id,
        'name': name,
        'notes': notes,
        'created': created.toIso8601String(),
        'source': {'firmware': sourceFirmware, 'model': sourceModel, 'volts': sourceVolts},
        'values': values,
      };

  static Profile fromJson(Map<String, dynamic> j) {
    if (j['format'] != 'phase-profile') throw const FormatException('This is not a Phase profile file.');
    final src = (j['source'] as Map?)?.cast<String, dynamic>() ?? const {};
    final values = <String, double>{};
    for (final e in (j['values'] as Map).entries) {
      // Only settings this app can change are ever taken from a file.
      final f = fieldById[e.key];
      if (f != null && f.editable && e.value is num) values[e.key as String] = (e.value as num).toDouble();
    }
    if (values.isEmpty) throw const FormatException('The profile holds no settings this app can use.');
    return Profile(
      id: j['id'] as String? ?? newId(),
      name: (j['name'] as String?)?.trim().isNotEmpty == true ? (j['name'] as String).trim() : 'Imported profile',
      notes: j['notes'] as String? ?? '',
      created: DateTime.tryParse(j['created'] as String? ?? '') ?? clock.now(),
      values: values,
      sourceFirmware: src['firmware'] as String? ?? '',
      sourceModel: src['model'] as String? ?? '',
      sourceVolts: (src['volts'] as num?)?.toDouble(),
    );
  }

  /// A profile of every editable setting in [image].
  static Profile capture(String name, MemoryImage image, {String firmware = '', String model = '', double? volts}) => Profile(
        id: newId(),
        name: name,
        created: clock.now(),
        values: {
          for (final f in fields)
            if (f.editable && image.has(f)) f.id: f.decode(image.raw(f)!),
        },
        sourceFirmware: firmware,
        sourceModel: model,
        sourceVolts: volts,
      );
}

class FaultEvent {
  FaultEvent(this.time, this.bikeId, this.bits);
  final DateTime time;
  final String bikeId;
  final int bits;

  Map<String, dynamic> toJson() => {'time': time.toIso8601String(), 'bikeId': bikeId, 'bits': bits};
  static FaultEvent fromJson(Map<String, dynamic> j) =>
      FaultEvent(DateTime.parse(j['time'] as String), j['bikeId'] as String, (j['bits'] as num).toInt());
}

class Settings {
  bool advanced = false;
  bool mph = false;
  bool seenSafety = false;

  /// Where to look for app updates, as typed. Empty means the built-in address.
  String updateFeed = '';

  /// Look for and fetch updates when the app starts.
  bool autoUpdate = true;

  Map<String, dynamic> toJson() => {'advanced': advanced, 'mph': mph, 'seenSafety': seenSafety, 'updateFeed': updateFeed, 'autoUpdate': autoUpdate};
  void load(Map<String, dynamic> j) {
    advanced = j['advanced'] as bool? ?? false;
    mph = j['mph'] as bool? ?? false;
    seenSafety = j['seenSafety'] as bool? ?? false;
    updateFeed = j['updateFeed'] as String? ?? '';
    autoUpdate = j['autoUpdate'] as bool? ?? true;
  }
}

class RideLogInfo {
  RideLogInfo(this.name, this.bytes);
  final String name;
  final int bytes;
}
