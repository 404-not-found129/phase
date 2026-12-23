/// Raising a bike's power settings above its reference tune by a chosen
/// amount, without touching anything else in the tune.
library;

import 'dart:math' as math;

import 'fields.dart';
import 'memory.dart';
import 'policy.dart';

/// The kinds of power that can be raised separately.
enum OverclockPart { battery, motor, speed, curve }

/// How much of the available room a ready-made step uses. The power curve
/// comes in last: it is the part that makes the most heat for what it gives.
enum OverclockLevel {
  none(0, 0),
  small(1 / 3, 0),
  medium(2 / 3, 0.5),
  big(1, 1);

  const OverclockLevel(this.share, this.curve);
  final double share;
  final double curve;
}

/// Works out overclocked settings for one bike. Every ceiling comes from
/// [policy], so this can ask for no more than a hand edit could.
class Overclock {
  const Overclock(this.policy);
  final Policy policy;

  /// The power curve is moved at most this share of the way to 100 %.
  static const curveReach = 0.5;

  static String? idOf(OverclockPart p) => switch (p) {
        OverclockPart.battery => 'line_current',
        OverclockPart.motor => 'phase_current',
        OverclockPart.speed => 'high_speed',
        OverclockPart.curve => null,
      };

  static final Set<String> fieldIds = {
    'line_current',
    'phase_current',
    'boost_line',
    'boost_phase',
    'high_speed',
    for (final r in curveRpms) powerCurveId(r),
  };

  double reference(String id) => policy.factory.valueOf(id) ?? 0;

  /// The most [id] may be raised to. Never below the reference.
  double ceiling(String id) => math.max(reference(id), policy.rangeFor(field(id))?.max ?? 0);

  /// Whether [part] can go above the reference as the bike is set up now.
  bool hasRoom(OverclockPart part) {
    final id = idOf(part);
    if (id != null) return policy.rangeFor(field(id)) != null && ceiling(id) > reference(id);
    return curve(1).entries.any((e) => e.value != policy.factory.rawOf(e.key));
  }

  /// [value] for a current or a speed, with the boost limit that goes with it.
  /// Boost is never left below the reference, nor below the limit it extends.
  Map<String, int> at(OverclockPart part, double value) {
    final id = idOf(part)!;
    final out = <String, int>{};
    final v = _put(out, id, value);
    final boost = switch (part) {
      OverclockPart.battery => 'boost_line',
      OverclockPart.motor => 'boost_phase',
      _ => null,
    };
    if (boost != null) _put(out, boost, math.max(reference(boost), v));
    return out;
  }

  /// Every reachable point of the power curve, raised by [share] of the reach.
  /// Each point moves by the same rule, so the curve keeps its shape.
  Map<String, int> curve(double share) {
    final out = <String, int>{};
    final open = policy.bike.allowAboveStockSpeed;
    for (final rpm in curveRpms) {
      final f = field(powerCurveId(rpm));
      if (policy.rangeFor(f) == null || !policy.factory.has(f)) continue;
      final base = reference(f.id);
      final want = open ? ((base + (100 - base) * curveReach * share) / 5).floorToDouble() * 5 : base;
      _put(out, f.id, math.max(base, want));
    }
    return out;
  }

  /// All power settings at one of the ready-made steps.
  Map<String, int> level(OverclockLevel l) {
    // Rounded up, so that even the small step does something wherever there
    // is any room at all. The ceiling still holds.
    double toward(String id) {
      final base = reference(id), want = base + (ceiling(id) - base) * l.share;
      return want <= base ? base : (want / _step(id) - 1e-9).ceilToDouble() * _step(id);
    }

    return {
      for (final p in const [OverclockPart.battery, OverclockPart.motor, OverclockPart.speed]) ...at(p, toward(idOf(p)!)),
      ...curve(l.curve),
    };
  }

  /// The step [img] is at, or null if it matches none of them.
  OverclockLevel? levelOf(MemoryImage img) {
    for (final l in OverclockLevel.values) {
      if (level(l).entries.every((e) => img.rawOf(e.key) == e.value)) return l;
    }
    return null;
  }

  /// Whether [img] runs any power setting above the reference.
  bool isRaised(MemoryImage img) => fieldIds.any((id) => (img.valueOf(id) ?? 0) > reference(id));

  double _step(String id) => id.endsWith('speed') ? 100 : (policy.rangeFor(field(id))?.step ?? 1);

  /// Stores [value], rounded down to the setting's step and kept in range.
  /// Returns what it became.
  double _put(Map<String, int> out, String id, double value) {
    final f = field(id), r = policy.rangeFor(f);
    final base = reference(id);
    if (r == null || !policy.factory.has(f)) return base;
    if ((value - base).abs() < 1e-9) {
      out[id] = policy.factory.raw(f)!;
      return base;
    }
    final step = _step(id);
    // A ceiling need not fall on a step, and going all the way means reaching it.
    var v = value >= r.max ? r.max : r.clamp((value / step + 1e-9).floorToDouble() * step);
    if (value > base && v < base) v = base;
    out[id] = v == base ? policy.factory.raw(f)! : f.encode(v);
    return v;
  }
}
