/// What may be changed on a given controller, how far, and the combination
/// rules no screen or preset can get around.
///
/// The ceilings come from the controller's own stock backup, never from
/// numbers baked into the app: a current limit can rise above stock only
/// when the rider has entered a battery rating that allows it, and never
/// past what the controller itself reports it was built for.
library;

import 'fields.dart';
import 'memory.dart';
import 'telemetry.dart';

/// Limits that belong to the bike rather than the controller. All optional;
/// anything left unknown keeps the stock value as the ceiling.
class BikeLimits {
  const BikeLimits({
    this.batteryContinuousA,
    this.batteryChargeA,
    this.allowAboveStockSpeed = false,
    this.allowFullMotorCurrent = false,
  });

  /// Continuous discharge rating of the pack's BMS.
  final double? batteryContinuousA;

  /// Largest charge current the pack accepts (caps regen).
  final double? batteryChargeA;

  /// Lets the fastest mode be raised above its stock speed, up to a
  /// field-weakening depth the vendor manual treats as normal.
  final bool allowAboveStockSpeed;

  /// Lets motor current be raised to the controller's own rating instead of
  /// stopping at the level the bike already uses in boost. The controller is
  /// built for that figure; whether the motor is, is the rider's call.
  final bool allowFullMotorCurrent;

  BikeLimits copyWith({
    double? Function()? batteryContinuousA,
    double? Function()? batteryChargeA,
    bool? allowAboveStockSpeed,
    bool? allowFullMotorCurrent,
  }) =>
      BikeLimits(
        batteryContinuousA: batteryContinuousA == null ? this.batteryContinuousA : batteryContinuousA(),
        batteryChargeA: batteryChargeA == null ? this.batteryChargeA : batteryChargeA(),
        allowAboveStockSpeed: allowAboveStockSpeed ?? this.allowAboveStockSpeed,
        allowFullMotorCurrent: allowFullMotorCurrent ?? this.allowFullMotorCurrent,
      );

  Map<String, dynamic> toJson() => {
        'batteryContinuousA': batteryContinuousA,
        'batteryChargeA': batteryChargeA,
        'allowAboveStockSpeed': allowAboveStockSpeed,
        'allowFullMotorCurrent': allowFullMotorCurrent,
      };

  factory BikeLimits.fromJson(Map<String, dynamic> j) => BikeLimits(
        batteryContinuousA: (j['batteryContinuousA'] as num?)?.toDouble(),
        batteryChargeA: (j['batteryChargeA'] as num?)?.toDouble(),
        allowAboveStockSpeed: j['allowAboveStockSpeed'] == true,
        allowFullMotorCurrent: j['allowFullMotorCurrent'] == true,
      );
}

/// An editable setting whose value on one controller is outside the range
/// this app offers for it. That is not a misread by itself: the vendor app
/// accepts more than this app chooses to set, and another tuner may have
/// used that room. Such a setting is shown and left alone.
class OddSetting {
  const OddSetting(this.field, this.raw);
  final Field field;
  final int raw;

  String get text => '${field.name} reads ${field.formatRaw(raw)}';
}

class Range {
  const Range(this.min, this.max, this.step);
  final double min;
  final double max;
  final double step;

  double clamp(double v) => v < min ? min : (v > max ? max : v);
  bool contains(double v) => v >= min - 1e-9 && v <= max + 1e-9;
}

/// Why a ceiling sits where it does, for showing next to the control.
enum CeilingReason {
  stock('Stock value. Enter your battery rating in bike settings to go higher.'),
  battery('Your battery rating.'),
  controller('What this controller is built for.'),
  factoryBoost('The level the factory already runs in boost.');

  const CeilingReason(this.text);
  final String text;
}

class Policy {
  Policy({required this.factory, this.bike = const BikeLimits(), this.nameplate});

  /// Ids of settings that read outside this app's range on this controller,
  /// and so are not offered for editing.
  late final Set<String> odd = {for (final o in oddSettings(factory)) o.field.id};

  /// The stock backup taken before anything was changed.
  final MemoryImage factory;
  final BikeLimits bike;
  final Nameplate? nameplate;

  double _f(String id) => factory.valueOf(id) ?? 0;

  double get stockLine => _f('line_current');
  double get stockPhase => _f('phase_current');
  double get stockBoostLine => _f('boost_line');
  double get stockBoostPhase => _f('boost_phase');
  double get factoryLimiter => _f('speed_limiter');
  double get stockHighSpeed => _f('high_speed');

  /// True when the controller's stored hardware rating agrees with the
  /// rating in its advertised model name. Only then is it used as a ceiling.
  bool get hardwareRatingConfirmed {
    final hw = _f('hw_line_max');
    final n = nameplate;
    return n != null && hw > 0 && (hw - n.amps).abs() <= 1 && hw >= stockLine;
  }

  double get controllerLineMax {
    final boost = stockBoostLine > stockLine ? stockBoostLine : stockLine;
    return hardwareRatingConfirmed ? _f('hw_line_max') : boost;
  }

  double get lineCeiling {
    final batt = bike.batteryContinuousA;
    if (batt == null) return stockLine;
    final c = controllerLineMax < batt ? controllerLineMax : batt;
    return c > stockLine ? c : stockLine;
  }

  CeilingReason get lineCeilingReason {
    final batt = bike.batteryContinuousA;
    if (batt == null || lineCeiling <= stockLine) {
      return batt == null ? CeilingReason.stock : (batt <= stockLine ? CeilingReason.battery : CeilingReason.controller);
    }
    if (batt < controllerLineMax) return CeilingReason.battery;
    return hardwareRatingConfirmed ? CeilingReason.controller : CeilingReason.factoryBoost;
  }

  double get _phaseBase => stockBoostPhase > stockPhase ? stockBoostPhase : stockPhase;

  /// The controller's own motor-current rating, when it can be believed: the
  /// battery-current rating stored beside it agrees with the model name, and
  /// the figure is neither below what the bike already runs nor absurd.
  double? get controllerPhaseMax {
    final hw = _f('hw_phase_max');
    if (!hardwareRatingConfirmed || hw < _phaseBase || hw > _f('hw_line_max') * 8) return null;
    return hw;
  }

  /// Motor current stops at the level the bike already uses in boost, unless
  /// the rider has allowed the controller's full rating.
  double get phaseCeiling => bike.allowFullMotorCurrent ? (controllerPhaseMax ?? _phaseBase) : _phaseBase;

  /// Highest speed the fastest mode may be set to.
  double get highSpeedCeiling {
    final lim = factoryLimiter;
    final stock = stockHighSpeed;
    if (!bike.allowAboveStockSpeed) return stock;
    final rated = _f('rated_speed');
    if (rated < 300) return stock;
    final embedded = (factory.rawOf('motor_an') ?? 0) >= 8;
    final byDepth = rated * (embedded ? 2.0 : 1.5);
    final c = byDepth < lim ? byDepth : lim;
    return c > stock ? (c / 100).floorToDouble() * 100 : stock;
  }

  double get regenCap {
    final charge = bike.batteryChargeA;
    if (charge != null) return charge;
    final stock = _f('regen_max');
    return stock > 8 ? stock : 8;
  }

  /// The allowed range for [f] on this controller, or null if it cannot be
  /// changed (see [whyUnavailable]).
  Range? rangeFor(Field f) {
    final e = f.edit;
    if (e == null || odd.contains(f.id)) return null;
    if (e.options != null) {
      final raws = e.options!.where((o) => o.selectable).map((o) => o.raw.toDouble());
      return Range(raws.reduce((a, b) => a < b ? a : b), raws.reduce((a, b) => a > b ? a : b), 1);
    }
    double half(double v) => (v / 2).ceilToDouble();
    switch (f.id) {
      case 'line_current':
        return stockLine <= 0 ? null : Range(half(stockLine), lineCeiling, e.step);
      case 'phase_current':
        return stockPhase <= 0 ? null : Range(half(stockPhase), phaseCeiling, e.step);
      case 'boost_line':
        final top = lineCeiling > stockBoostLine ? lineCeiling : stockBoostLine;
        return stockBoostLine <= 0 ? null : Range(half(stockBoostLine), top, e.step);
      case 'boost_phase':
        return stockBoostPhase <= 0 ? null : Range(half(stockBoostPhase), phaseCeiling, e.step);
      case 'high_speed':
      case 'mid_speed':
      case 'low_speed':
        final lim = factoryLimiter;
        if (lim <= 0) return null;
        final top = highSpeedCeiling > 0 ? highSpeedCeiling : lim;
        return Range(lim < 300 ? lim : 300, top, e.step);
      case 'speed_limiter':
        final lim = factoryLimiter;
        return lim <= 0 ? null : Range(lim < 1000 ? lim : 1000, lim, e.step);
      case 'boost_duration':
        final d = _f('boost_duration');
        return d <= 0 ? null : Range(0, d * 2, e.step);
      case 'regen_normal':
        final cap = regenCap < 10 ? regenCap : 10.0;
        return Range(0, cap, e.step);
      case 'regen_max':
        final cap = regenCap < 20 ? regenCap : 20.0;
        return Range(0, cap, e.step);
    }
    if (f.id.startsWith('power_')) {
      final rpm = int.parse(f.id.substring(6));
      if (factoryLimiter <= 0 || rpm >= factoryLimiter) return null;
      // Raising the curve deepens field weakening, so without the explicit
      // opt-in a point can only come down from where the factory put it.
      final stock = _f(f.id);
      return Range(e.min!, bike.allowAboveStockSpeed ? e.max! : stock, e.step);
    }
    if (e.min == null || e.max == null) return null;
    return Range(e.min!, e.max!, e.step);
  }

  String? whyUnavailable(Field f, MemoryImage current) {
    if (f.lock != null) return f.lock!.reason;
    final e = f.edit!;
    if (odd.contains(f.id)) {
      return 'On this controller it reads ${f.formatRaw(factory.raw(f) ?? 0)}, outside the range this app works in, so it is left exactly as it is.';
    }
    if (e.requiresNonZero && (current.raw(f) ?? 0) == 0) {
      return 'This controller has the feature switched off, and the vendor app will not turn it on either.';
    }
    if (rangeFor(f) != null) return null;
    if (f.id.startsWith('power_')) return 'At or above the factory speed limiter, so the motor never gets here.';
    return 'The stock backup has no usable value to build a safe range from.';
  }

  /// Rules over a complete proposed state, given what the controller holds
  /// now. An empty list means the change is allowed.
  ///
  /// Only fields that actually change are range-checked, and putting a field
  /// back to its stock value is always allowed. An ordering rule that the
  /// stock tune itself breaks is tolerated for as long as the fields involved
  /// still hold their stock values.
  List<String> violations(Map<int, int> words, {MemoryImage? current}) {
    final img = MemoryImage(words);
    final now = current ?? factory;
    double g(String id) => img.valueOf(id) ?? 0;
    bool isStock(String id) {
      final f = field(id);
      return img.raw(f) == factory.raw(f);
    }

    final out = <String>[];

    for (final f in fields) {
      if (!f.editable) continue;
      final cw = now[f.addr], w = words[f.addr];
      if (cw == null || w == null || f.raw(cw) == f.raw(w)) continue;
      if (factory.raw(f) == f.raw(w)) continue;
      final r = rangeFor(f);
      if (r == null) {
        out.add('${f.name} cannot be changed on this controller.');
        continue;
      }
      final v = f.value(w);
      final opts = f.edit!.options;
      if (opts != null) {
        if (!opts.any((o) => o.selectable && o.raw == f.raw(w))) {
          out.add('${f.name}: that option is not offered.');
        }
      } else if (!r.contains(v)) {
        out.add('${f.name} ${f.format(w)} is outside ${_fmt(r.min)} to ${_fmt(r.max)} ${f.unit}.'.trim());
      }
    }

    if (g('boost_line') < g('line_current') && !(isStock('boost_line') && isStock('line_current'))) {
      out.add('Boost battery current must not be below the battery current limit.');
    }
    if (g('boost_phase') < g('phase_current') && !(isStock('boost_phase') && isStock('phase_current'))) {
      out.add('Boost motor current must not be below the motor current limit.');
    }
    final lo = g('low_speed'), mid = g('mid_speed'), hi = g('high_speed'), lim = g('speed_limiter');
    const speedIds = ['low_speed', 'mid_speed', 'high_speed', 'speed_limiter'];
    if (!(lo <= mid && mid <= hi && hi <= lim && lim <= factoryLimiter) && !speedIds.every(isStock)) {
      out.add('Speeds must rise in order: mode 1 ${lo.round()}, mode 2 ${mid.round()}, mode 3 ${hi.round()}, '
          'limiter ${lim.round()}, factory limiter ${factoryLimiter.round()} RPM.');
    }
    if (g('regen_max') < g('regen_normal') && !(isStock('regen_max') && isStock('regen_normal'))) {
      out.add('Peak regen current must not be below the normal regen current.');
    }
    final rpms = curveRpms.where((r) => r <= factoryLimiter).toList();
    for (var i = 1; i < rpms.length; i++) {
      final ia = powerCurveId(rpms[i - 1]), ib = powerCurveId(rpms[i]);
      final a = g(ia), b = g(ib);
      if (b > a && !(isStock(ia) && isStock(ib))) {
        out.add('The power curve must not rise with speed (${rpms[i - 1]} RPM ${a.round()}%, ${rpms[i]} RPM ${b.round()}%).');
        break;
      }
    }
    return out;
  }

  /// Editable settings whose present value is outside the range this app
  /// offers. See [OddSetting]: these are left alone, not treated as damage.
  static List<OddSetting> oddSettings(MemoryImage img) {
    final out = <OddSetting>[];
    for (final f in fields) {
      final e = f.edit;
      if (e == null || !img.has(f)) continue;
      final raw = img.raw(f)!;
      if (e.options != null) {
        if (!e.options!.any((o) => o.raw == raw)) out.add(OddSetting(f, raw));
        continue;
      }
      if (e.min == null || e.max == null) continue;
      if (e.requiresNonZero && raw == 0) continue;
      final v = f.decode(raw);
      if (v < e.min! - 1e-9 || v > e.max! + 1e-9) out.add(OddSetting(f, raw));
    }
    return out;
  }

  /// Signs that this app is not reading the controller's memory the way the
  /// controller means it: facts from different parts of memory that should
  /// agree with each other, with the model name and with the live battery
  /// voltage, and do not. An empty list means the layout fits.
  ///
  /// These are deliberately loose. They are there to catch a memory map
  /// that does not belong to this firmware, where values come out wild, not
  /// to judge anybody's tune.
  static List<String> misreads(MemoryImage img, {Nameplate? nameplate, double? liveVolts}) {
    final out = <String>[];
    double? g(String id) => img.valueOf(id);

    final line = g('line_current'), phase = g('phase_current');
    if (line != null && (line < 5 || line > 1500)) out.add('Battery current limit reads ${_fmt(line)} A.');
    if (phase != null && (phase < 5 || phase > 3000)) out.add('Motor current limit reads ${_fmt(phase)} A.');
    if (line != null && phase != null && line >= 5 && phase >= 5 && phase < line * 0.5) {
      out.add('Motor current limit reads ${_fmt(phase)} A, under half the battery current limit of ${_fmt(line)} A.');
    }

    final rv = g('rated_voltage');
    if (rv != null) {
      if (rv < 20 || rv > 140) {
        out.add('Rated battery voltage reads ${_fmt(rv)} V.');
      } else {
        if (nameplate != null && (rv - nameplate.volts).abs() > nameplate.volts * 0.4) {
          out.add('Rated battery voltage reads ${_fmt(rv)} V on a controller named for ${nameplate.volts} V.');
        }
        if (liveVolts != null && liveVolts > 5 && (liveVolts < rv * 0.55 || liveVolts > rv * 1.5)) {
          out.add('The battery measures ${_fmt(liveVolts)} V, but the rated voltage setting reads ${_fmt(rv)} V.');
        }
      }
    }

    final pp = g('pole_pairs');
    if (pp != null && (pp < 1 || pp > 64)) out.add('Motor pole pairs reads ${_fmt(pp)}.');

    final hi = g('high_speed'), lim = g('speed_limiter');
    if (hi != null && (hi < 300 || hi > 60000)) out.add('Mode 3 top speed reads ${_fmt(hi)} RPM.');
    if (lim != null && (lim < 300 || lim > 60000)) out.add('Speed limiter reads ${_fmt(lim)} RPM.');

    final tl = g('throttle_low'), th = g('throttle_high');
    if (tl != null && th != null && !(tl >= 0.2 && tl < th && th <= 5.0)) {
      out.add('Throttle voltages read ${tl.toStringAsFixed(2)} V closed and ${th.toStringAsFixed(2)} V full.');
    }
    return out;
  }

  static String _fmt(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
}
