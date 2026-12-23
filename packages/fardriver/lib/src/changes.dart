/// A set of proposed edits, and the ready-made tunes that produce them.
library;

import 'dart:math' as math;

import 'fields.dart';
import 'memory.dart';
import 'policy.dart';

class Change {
  const Change(this.field, this.from, this.to);
  final Field field;
  final int from;
  final int to;

  bool get increases => field.decode(to) > field.decode(from);
}

/// Edits to apply together. Built from a draft of field id to raw value;
/// entries equal to what the controller already holds are dropped.
class ChangeSet {
  ChangeSet._(this.changes);

  final List<Change> changes;

  bool get isEmpty => changes.isEmpty;
  int get length => changes.length;

  factory ChangeSet.fromDraft(MemoryImage current, Map<String, int> draft) {
    final list = <Change>[];
    for (final e in draft.entries) {
      final f = fieldById[e.key];
      if (f == null || !f.editable) continue;
      final from = current.raw(f);
      if (from == null || from == e.value) continue;
      list.add(Change(f, from, e.value));
    }
    list.sort((a, b) => a.field.addr != b.field.addr ? a.field.addr - b.field.addr : a.field.lo - b.field.lo);
    return ChangeSet._(List.unmodifiable(list));
  }

  /// A draft that puts every editable field back to its value in [target].
  static Map<String, int> draftToMatch(MemoryImage target) => {
        for (final f in fields)
          if (f.editable && target.has(f)) f.id: target.raw(f)!,
      };

  /// [words] with every change merged in.
  Map<int, int> applyTo(Map<int, int> words) {
    final out = Map.of(words);
    for (final c in changes) {
      final w = out[c.field.addr];
      if (w != null) out[c.field.addr] = c.field.merge(w, c.to);
    }
    return out;
  }

  // Limits that contain another limit. Raising one of these goes first and
  // lowering one goes last, so the controller never holds a boost below its
  // maximum or a mode speed above the limiter, even for a moment.
  static const _containers = {'speed_limiter', 'boost_line', 'boost_phase', 'regen_max', 'high_speed'};
  static const _contained = {'line_current', 'phase_current', 'regen_normal', 'low_speed', 'mid_speed'};

  /// Word addresses in the order they should be written.
  List<int> get writeOrder {
    final rank = <int, int>{};
    for (final c in changes) {
      final id = c.field.id;
      var r = 1;
      if (_containers.contains(id)) r = c.increases ? 0 : 2;
      if (_contained.contains(id)) r = c.increases ? 2 : 0;
      final old = rank[c.field.addr];
      rank[c.field.addr] = old == null ? r : math.min(old, r);
    }
    final addrs = rank.keys.toList()..sort((a, b) => rank[a] != rank[b] ? rank[a]! - rank[b]! : a - b);
    return addrs;
  }

  List<Change> changesAt(int addr) => changes.where((c) => c.field.addr == addr).toList();
}

/// One instruction in a preset, resolved against a particular controller.
sealed class PresetOp {
  const PresetOp(this.id);
  final String id;
}

/// The controller's own stock value.
final class Stock extends PresetOp {
  const Stock(super.id);
}

/// A fixed value in display units.
final class Fixed extends PresetOp {
  const Fixed(super.id, this.value);
  final double value;
}

/// A fraction of the stock value.
final class OfStock extends PresetOp {
  const OfStock(super.id, this.factor, {this.roundTo = 1});
  final double factor;
  final double roundTo;
}

/// As high as the policy allows on this bike.
final class Ceiling extends PresetOp {
  const Ceiling(super.id);
}

/// Stock, raised to at least [value].
final class AtLeast extends PresetOp {
  const AtLeast(super.id, this.value);
  final double value;
}

/// Stock, lowered to at most [value].
final class AtMost extends PresetOp {
  const AtMost(super.id, this.value);
  final double value;
}

/// The reference value moved [share] of the way to 100 %, in steps of five.
/// Applied to every point of a curve it keeps the curve's shape, so a curve
/// that never rose with speed still does not.
final class TowardFull extends PresetOp {
  const TowardFull(super.id, this.share);
  final double share;
}

/// A fraction of what another setting ends up at in this same tune. Used for
/// the lower modes, which only make sense next to the fastest one.
final class ShareOf extends PresetOp {
  const ShareOf(super.id, this.other, this.factor, {this.roundTo = 100});
  final String other;
  final double factor;
  final double roundTo;
}

/// How the ready-made tunes are sorted on screen.
enum PresetGroup {
  start('Starting points'),
  riding('For the ride'),
  power('More power');

  const PresetGroup(this.title);
  final String title;
}

class Preset {
  const Preset({
    required this.id,
    required this.name,
    required this.tagline,
    required this.description,
    required this.ops,
    this.group = PresetGroup.start,
  });

  final PresetGroup group;

  final String id;
  final String name;
  final String tagline;
  final String description;

  /// What the preset does to the reference tune. Every editable setting the
  /// ops do not mention goes back to its reference value, so a preset is a
  /// complete tune and leaves nothing of whatever was on the bike before.
  final List<PresetOp> ops;

  /// Lifts the power curve, and with it field weakening, above the reference.
  bool get raisesCurve => ops.any((o) => o is TowardFull);
}

const List<String> _currentIds = ['line_current', 'phase_current', 'boost_line', 'boost_phase'];
const List<String> _speedIds = ['low_speed', 'mid_speed', 'high_speed'];
const List<String> _ratioIds = ['low_line_ratio', 'mid_line_ratio', 'low_phase_ratio', 'mid_phase_ratio'];

/// Every mode gets everything, so the gear switch no longer holds power back.
const List<PresetOp> _allModesOpen = [
  AtLeast('low_phase_ratio', 100),
  AtLeast('low_line_ratio', 100),
  AtLeast('mid_phase_ratio', 100),
  AtLeast('mid_line_ratio', 100),
];

/// The ready-made tunes. None of them carries a current or speed figure of
/// its own: each is worked out from the connected controller's reference
/// tune (its stock backup, or the tune found on a bike that had already been
/// changed) and clamped by [Policy], so the same preset is safe on different
/// bikes.
final List<Preset> presets = [
  const Preset(
    id: 'stock',
    name: 'Stock',
    tagline: 'As it left the factory',
    description: 'Puts every setting this app can change back to the values in your stock backup.',
    ops: [],
  ),
  Preset(
    id: 'learner',
    name: 'Learner',
    tagline: 'Gentle and capped',
    description: 'For a first-time or younger rider. About 60% of stock power, a soft throttle and every mode capped at 70% of its stock speed.',
    ops: [
      const OfStock('line_current', 0.6),
      const OfStock('phase_current', 0.7),
      // Boost comes down too, so a boost button cannot undo the cap.
      const OfStock('boost_line', 0.6),
      const OfStock('boost_phase', 0.7),
      const Fixed('throttle_profile', 0),
      const AtMost('throttle_accel', 24),
      for (final id in _speedIds) OfStock(id, 0.7, roundTo: 100),
      for (final id in _ratioIds) Stock(id),
    ],
  ),
  Preset(
    id: 'half',
    name: 'Half power',
    tagline: 'Getting used to a big bike',
    description: 'Half the normal power and 60% of top speed with a soft throttle, for the first rides on a strong bike. '
        'On a big 72 V bike half is still a lot: it is not a setting for children.',
    ops: const [
      OfStock('line_current', 0.5),
      OfStock('phase_current', 0.5),
      OfStock('boost_line', 0.5),
      OfStock('boost_phase', 0.5),
      Fixed('throttle_profile', 0),
      AtMost('throttle_accel', 28),
      OfStock('high_speed', 0.6, roundTo: 100),
      OfStock('mid_speed', 0.6, roundTo: 100),
      OfStock('low_speed', 0.6, roundTo: 100),
    ],
  ),
  Preset(
    id: 'yard',
    name: 'Backyard',
    tagline: 'Small spaces',
    description: 'Top speed cut to 40% with enough pull left to be fun, for riding where a fence is never far away.',
    ops: const [
      OfStock('line_current', 0.7),
      OfStock('phase_current', 0.7),
      OfStock('boost_line', 0.7),
      OfStock('boost_phase', 0.7),
      Fixed('throttle_profile', 0),
      AtMost('throttle_accel', 32),
      OfStock('high_speed', 0.4, roundTo: 100),
      OfStock('mid_speed', 0.4, roundTo: 100),
      OfStock('low_speed', 0.4, roundTo: 100),
    ],
  ),
  Preset(
    id: 'trail',
    group: PresetGroup.riding,
    name: 'Trail',
    tagline: 'Control on loose ground',
    description: 'Stock power with a linear, progressive throttle and calmer lower modes, so the rear tyre is easier to keep hooked up.',
    ops: [
      for (final id in _currentIds) Stock(id),
      for (final id in _speedIds) Stock(id),
      const Fixed('throttle_profile', 0),
      const Fixed('throttle_accel', 40),
      const AtMost('low_phase_ratio', 60),
      const AtMost('low_line_ratio', 40),
      const AtMost('mid_phase_ratio', 80),
      const AtMost('mid_line_ratio', 60),
    ],
  ),
  Preset(
    id: 'street',
    group: PresetGroup.riding,
    name: 'Street',
    tagline: 'Crisp everyday response',
    description: 'Stock power and speeds with the Sport throttle character and a quicker pickup.',
    ops: [
      for (final id in _currentIds) Stock(id),
      for (final id in _speedIds) Stock(id),
      for (final id in _ratioIds) Stock(id),
      const Fixed('throttle_profile', 1),
      const Fixed('throttle_accel', 64),
    ],
  ),
  Preset(
    id: 'pit',
    name: 'Pit bike',
    tagline: 'Small wheels, smooth hands',
    description: 'Normal power with a throttle that starts gently and then pulls properly. '
        'Short, light bikes jump forward on a sharp throttle, and this takes that away without making them slow.',
    group: PresetGroup.riding,
    ops: [
      for (final id in _currentIds) Stock(id),
      for (final id in _speedIds) Stock(id),
      const Fixed('throttle_profile', 0),
      const Fixed('throttle_accel', 48),
      const AtMost('low_phase_ratio', 70),
      const AtMost('low_line_ratio', 60),
      const AtLeast('mid_phase_ratio', 85),
      const AtLeast('mid_line_ratio', 80),
    ],
  ),
  Preset(
    id: 'enduro',
    name: 'Enduro',
    tagline: 'Long days off road',
    description: 'Normal power with an even throttle. Mode 1 is for rocks and roots, mode 2 for flowing trail, mode 3 for open ground. '
        'Battery draw is trimmed by a tenth, which adds up over a day.',
    group: PresetGroup.riding,
    ops: [
      const OfStock('line_current', 0.9),
      const Stock('phase_current'),
      const Stock('boost_line'),
      const Stock('boost_phase'),
      for (final id in _speedIds) Stock(id),
      const Fixed('throttle_profile', 0),
      const Fixed('throttle_accel', 52),
      const Fixed('low_phase_ratio', 65),
      const Fixed('low_line_ratio', 45),
      const Fixed('mid_phase_ratio', 85),
      const Fixed('mid_line_ratio', 75),
    ],
  ),
  Preset(
    id: 'mx',
    name: 'Motocross',
    tagline: 'Sharp, at normal power',
    description: 'Full normal power in every mode with a quick Sport throttle and quick roll-off for setting up corners. '
        'No limit is raised, so it asks nothing extra of the motor or battery.',
    group: PresetGroup.riding,
    ops: [
      for (final id in _currentIds) Stock(id),
      for (final id in _speedIds) Stock(id),
      ..._allModesOpen,
      const Fixed('throttle_profile', 1),
      const Fixed('throttle_accel', 96),
      const AtLeast('throttle_decel', 96),
    ],
  ),
  Preset(
    id: 'three',
    name: 'Three in one',
    tagline: 'A different bike in each mode',
    description: 'Makes the gear switch worth using. Mode 1 is a gentle bike held to 45% of top speed, mode 2 is a trail bike at 70%, '
        'and mode 3 is everything the bike normally has.',
    group: PresetGroup.riding,
    ops: [
      for (final id in _currentIds) Stock(id),
      const Stock('high_speed'),
      const ShareOf('mid_speed', 'high_speed', 0.7),
      const ShareOf('low_speed', 'high_speed', 0.45),
      const Fixed('low_phase_ratio', 45),
      const Fixed('low_line_ratio', 35),
      const Fixed('mid_phase_ratio', 75),
      const Fixed('mid_line_ratio', 65),
      const Fixed('throttle_profile', 0),
      const Fixed('throttle_accel', 56),
    ],
  ),
  Preset(
    id: 'wet',
    name: 'Mud and wet',
    tagline: 'Hard to spin the tyre',
    description: 'For mud, wet grass and snow. Pull is cut to 65% and builds slowly, so the rear tyre has time to grip instead of spinning up.',
    group: PresetGroup.riding,
    ops: const [
      OfStock('line_current', 0.75),
      OfStock('phase_current', 0.65),
      OfStock('boost_line', 0.75),
      OfStock('boost_phase', 0.65),
      Fixed('throttle_profile', 0),
      AtMost('throttle_accel', 20),
      OfStock('high_speed', 0.8, roundTo: 100),
      OfStock('mid_speed', 0.8, roundTo: 100),
      OfStock('low_speed', 0.8, roundTo: 100),
    ],
  ),
  Preset(
    id: 'range',
    name: 'Long range',
    tagline: 'More riding per charge',
    description: 'Caps battery draw at 60% and top speed at 75%, which is where a small bike burns most of its charge. '
        'Pull from a standstill is trimmed only a little.',
    group: PresetGroup.riding,
    ops: const [
      OfStock('line_current', 0.6),
      OfStock('phase_current', 0.85),
      OfStock('boost_line', 0.6),
      OfStock('boost_phase', 0.85),
      Fixed('throttle_profile', 0),
      AtMost('throttle_accel', 40),
      OfStock('high_speed', 0.75, roundTo: 100),
      OfStock('mid_speed', 0.75, roundTo: 100),
      OfStock('low_speed', 0.75, roundTo: 100),
    ],
  ),
  Preset(
    id: 'home',
    name: 'Get home',
    tagline: 'Nurse a low battery',
    description: 'For the last stretch on a nearly empty pack. Power and speed drop to a little over half, '
        'which keeps the voltage from sagging into the cutoff.',
    group: PresetGroup.riding,
    ops: const [
      OfStock('line_current', 0.55),
      OfStock('phase_current', 0.6),
      OfStock('boost_line', 0.55),
      OfStock('boost_phase', 0.6),
      Fixed('throttle_profile', 0),
      AtMost('throttle_accel', 24),
      OfStock('high_speed', 0.55, roundTo: 100),
      OfStock('mid_speed', 0.55, roundTo: 100),
      OfStock('low_speed', 0.55, roundTo: 100),
    ],
  ),
  Preset(
    id: 'torque',
    group: PresetGroup.power,
    name: 'Torque',
    tagline: 'Maximum pull',
    description: 'Raises motor current, which sets pulling force, and battery current as far as this bike\'s limits allow, '
        'opens up the lower modes and sharpens the throttle. Top speed is left where it was.',
    ops: [
      const Ceiling('line_current'),
      const Ceiling('phase_current'),
      const Stock('boost_line'),
      const Ceiling('boost_phase'),
      for (final id in _speedIds) Stock(id),
      const Fixed('throttle_profile', 1),
      const Fixed('throttle_accel', 128),
      const AtLeast('low_phase_ratio', 60),
      const AtLeast('low_line_ratio', 45),
      const AtLeast('mid_phase_ratio', 85),
      const AtLeast('mid_line_ratio', 75),
    ],
  ),
  Preset(
    id: 'wheelie',
    name: 'Wheelie',
    tagline: 'Front wheel up',
    description: 'Motor current, which is what lifts the front wheel, goes as high as this bike allows in every mode. '
        'The throttle stays linear and drops off quickly when closed, so you can balance on it instead of being thrown by it. '
        'Cover the rear brake: it is what brings the front back down. Learn it somewhere soft, in full gear.',
    group: PresetGroup.power,
    ops: [
      const Stock('line_current'),
      const Ceiling('phase_current'),
      const Stock('boost_line'),
      const Ceiling('boost_phase'),
      for (final id in _speedIds) Stock(id),
      ..._allModesOpen,
      const Fixed('throttle_profile', 0),
      const Fixed('throttle_accel', 96),
      const AtLeast('throttle_decel', 128),
    ],
  ),
  Preset(
    id: 'hill',
    name: 'Hill climb',
    tagline: 'For steep ground',
    description: 'Full motor current with an even throttle, and top speed held to 65% so the power goes into climbing. '
        'Long slow climbs are the hottest work a motor does: watch its temperature on the Live tab and let it rest.',
    group: PresetGroup.power,
    ops: const [
      Stock('line_current'),
      Ceiling('phase_current'),
      Stock('boost_line'),
      Ceiling('boost_phase'),
      OfStock('high_speed', 0.65, roundTo: 100),
      OfStock('mid_speed', 0.65, roundTo: 100),
      OfStock('low_speed', 0.65, roundTo: 100),
      ..._allModesOpen,
      Fixed('throttle_profile', 0),
      Fixed('throttle_accel', 56),
    ],
  ),
  Preset(
    id: 'sand',
    name: 'Deep sand',
    tagline: 'Keeps you moving',
    description: 'Sand drags hard, so motor current goes as high as this bike allows in every mode, fed in evenly so the tyre does not dig a hole. '
        'It works the motor all the time: check its temperature on the Live tab.',
    group: PresetGroup.power,
    ops: [
      const Stock('line_current'),
      const Ceiling('phase_current'),
      const Stock('boost_line'),
      const Ceiling('boost_phase'),
      for (final id in _speedIds) Stock(id),
      ..._allModesOpen,
      const Fixed('throttle_profile', 0),
      const Fixed('throttle_accel', 72),
    ],
  ),
  Preset(
    id: 'race',
    name: 'Race',
    tagline: 'Quick out of corners',
    description: 'Both current limits as high as this bike allows, a sharp Sport throttle and quick roll-off, with full power in every mode. '
        'Top speed is left where it was, so the motor runs cooler than in Max or Overclock.',
    group: PresetGroup.power,
    ops: [
      const Ceiling('line_current'),
      const Ceiling('phase_current'),
      const Stock('boost_line'),
      const Ceiling('boost_phase'),
      for (final id in _speedIds) Stock(id),
      ..._allModesOpen,
      const Fixed('throttle_profile', 1),
      const Fixed('throttle_accel', 112),
      const AtLeast('throttle_decel', 96),
    ],
  ),
  Preset(
    id: 'speed',
    group: PresetGroup.power,
    name: 'Speed',
    tagline: 'Maximum top speed',
    description: 'Raises the speed limit of the fastest mode as far as the motor and its speed limiter allow. '
        'Power and throttle feel are left where they were.',
    ops: [
      for (final id in _currentIds) Stock(id),
      const Ceiling('high_speed'),
      const Stock('mid_speed'),
      const Stock('low_speed'),
      for (final id in _ratioIds) Stock(id),
    ],
  ),
  Preset(
    id: 'max',
    group: PresetGroup.power,
    name: 'Max',
    tagline: 'Torque and speed together',
    description: 'Maximum pull and maximum top speed at once: both current limits and the fastest mode go as far as your controller, '
        'battery rating and motor permit, with the lower modes opened up and a sharp throttle. '
        'It never goes past the limits shown in bike settings, and it leaves field weakening alone.',
    ops: [
      const Ceiling('line_current'),
      const Ceiling('phase_current'),
      const Stock('boost_line'),
      const Ceiling('boost_phase'),
      const Ceiling('high_speed'),
      const Stock('mid_speed'),
      const Stock('low_speed'),
      const Fixed('throttle_profile', 1),
      const Fixed('throttle_accel', 128),
      const AtLeast('low_phase_ratio', 60),
      const AtLeast('low_line_ratio', 45),
      const AtLeast('mid_phase_ratio', 85),
      const AtLeast('mid_line_ratio', 75),
    ],
  ),
  Preset(
    id: 'overclock',
    name: 'Overclock',
    tagline: 'Past Max, hot',
    description: 'Max, plus two things Max leaves alone: full power in every mode, and a raised power curve so the bike keeps pulling near top speed '
        'where it normally fades. That extra comes from field weakening, which runs the motor hot and drains the battery quickly. '
        'For short runs. Watch motor temperature on the Live tab.',
    group: PresetGroup.power,
    ops: [
      const Ceiling('line_current'),
      const Ceiling('phase_current'),
      const Stock('boost_line'),
      const Ceiling('boost_phase'),
      const Ceiling('high_speed'),
      const Stock('mid_speed'),
      const Stock('low_speed'),
      ..._allModesOpen,
      const Fixed('throttle_profile', 1),
      const Fixed('throttle_accel', 128),
      for (final rpm in curveRpms) TowardFull(powerCurveId(rpm), 0.5),
    ],
  ),
];

class ResolvedPreset {
  ResolvedPreset(this.draft, this.notes);

  /// Field id to raw value.
  final Map<String, int> draft;

  /// Places where the preset wanted more than this bike allows.
  final List<String> notes;
}

/// Works out what [preset] means on this controller. [level] is how the
/// reference tune is named in notes: "stock", or something like "the old
/// tune's level" on a bike that was tuned before this app saw it.
ResolvedPreset resolvePreset(Preset preset, Policy policy, {String level = 'stock'}) {
  final stock = policy.factory;
  final draft = <String, int>{...ChangeSet.draftToMatch(stock)};
  final notes = <String>[];

  for (final op in preset.ops) {
    final f = fieldById[op.id]!;
    final base = stock.value(f);
    if (base == null) continue;
    final r = policy.rangeFor(f);
    if (r == null) {
      if (op is! Stock && policy.odd.contains(f.id)) {
        notes.add('${f.name} is left as it is: it reads ${f.formatRaw(stock.raw(f)!)} here, outside the range this app works in.');
      }
      continue;
    }

    // Raising the power curve needs the same go-ahead as more speed. Without
    // it the curve stays put, and one note below says so for all its points.
    if (op is TowardFull && !policy.bike.allowAboveStockSpeed) continue;

    final want = switch (op) {
      Stock() => base,
      TowardFull(:final share) => math.max(base, ((base + (100 - base) * share) / 5).floorToDouble() * 5),
      ShareOf(:final other, :final factor, :final roundTo) =>
        ((field(other).decode(draft[other] ?? stock.raw(field(other)) ?? 0) * factor) / roundTo).round() * roundTo,
      Fixed(:final value) => value,
      OfStock(:final factor, :final roundTo) => ((base * factor) / roundTo).round() * roundTo,
      Ceiling() => r.max > base ? r.max : base,
      AtLeast(:final value) => base > value ? base : value,
      AtMost(:final value) => base < value ? base : value,
    };

    // A stock value is always allowed back, even if it sits outside the
    // range offered for new edits.
    final value = (op is Stock) ? base : r.clamp(want.toDouble());
    if (op is! Stock && (value - want).abs() > 1e-6) {
      notes.add('${f.name}: wanted ${_n(want.toDouble())}, limited to ${_n(value)} ${f.unit}'.trim());
    }
    draft[f.id] = (op is Stock) ? stock.raw(f)! : f.encode(value);
  }

  _keepConsistent(draft, stock);

  // Where a preset reaches for a ceiling, say what is holding that ceiling down.
  bool reaches(String id) => preset.ops.any((o) => o is Ceiling && o.id == id);
  if (reaches('line_current')) {
    if (policy.bike.batteryContinuousA == null) {
      notes.add('Battery current stays at $level because no battery rating has been entered.');
    } else if (policy.lineCeiling <= policy.stockLine) {
      notes.add('Battery current is already at the most this controller and battery allow.');
    }
  }
  if (reaches('phase_current')) {
    final full = policy.controllerPhaseMax;
    if (!policy.bike.allowFullMotorCurrent && full != null && full > policy.phaseCeiling) {
      notes.add('Motor current stops at ${_n(policy.phaseCeiling)} A, the level the bike already uses in boost. '
          'Allowing full motor current would take it to the controller\'s ${_n(full)} A.');
    } else if (policy.phaseCeiling <= policy.stockPhase) {
      notes.add('Motor current is already at the most this bike allows.');
    }
  }
  if (reaches('high_speed')) {
    if (!policy.bike.allowAboveStockSpeed) {
      notes.add('Top speed stays at ${_n(policy.stockHighSpeed)} RPM because going faster has not been allowed for this bike.');
    } else if (policy.highSpeedCeiling <= policy.stockHighSpeed) {
      notes.add('Top speed is already at the most the motor and its speed limiter allow.');
    }
  }
  if (preset.raisesCurve && !policy.bike.allowAboveStockSpeed) {
    notes.add('The power curve stays as it is because going faster has not been allowed for this bike.');
  }
  return ResolvedPreset(draft, notes);
}

/// Nudges dependent limits so a draft never breaks an ordering rule: boost
/// follows the maximum up, peak regen follows normal regen up, and mode
/// speeds stay in order.
void _keepConsistent(Map<String, int> draft, MemoryImage base) {
  double v(String id) {
    final f = field(id);
    return f.decode(draft[id] ?? base.raw(f) ?? 0);
  }

  void raiseTo(String id, double value) {
    if (v(id) < value) draft[id] = field(id).encode(value);
  }

  void lowerTo(String id, double value) {
    if (v(id) > value) draft[id] = field(id).encode(value);
  }

  raiseTo('boost_line', v('line_current'));
  raiseTo('boost_phase', v('phase_current'));
  raiseTo('regen_max', v('regen_normal'));
  lowerTo('high_speed', v('speed_limiter'));
  lowerTo('mid_speed', v('high_speed'));
  lowerTo('low_speed', v('mid_speed'));
}

/// Applies the same ordering fixes to a hand-edited draft.
void keepDraftConsistent(Map<String, int> draft, MemoryImage current) => _keepConsistent(draft, current);

String _n(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
