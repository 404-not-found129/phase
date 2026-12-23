import 'dart:math' as math;

import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'bike_settings.dart';
import 'preset_choice.dart';
import 'review.dart';

/// Raises power above the reference tune and leaves the rest of the tune
/// alone. Like every other edit, nothing reaches the bike before Review.
class OverclockPage extends StatelessWidget {
  const OverclockPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const OverclockPage()));

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final pol = app.policy, img = app.effective;
    if (!app.canWrite || pol == null || img == null) {
      return const SubPage(title: 'Overclock', children: [Empty(title: 'No bike to overclock', body: 'Connect a bike and unlock tuning first.')]);
    }
    final oc = Overclock(pol);
    final limits = app.bike!.limits;
    final n = app.pending.length;
    final level = oc.levelOf(img);
    final open = Policy(
      factory: pol.factory,
      nameplate: pol.nameplate,
      bike: limits.copyWith(allowAboveStockSpeed: true, allowFullMotorCurrent: true),
    );

    void set(Map<String, int> values) {
      final onlyThis = app.draft.keys.every(Overclock.fieldIds.contains);
      app.setDraftMany(values, label: onlyThis ? 'Overclock' : null);
    }

    // Lifting a limit makes more room, so a step already chosen is worked
    // out again to use it.
    void lift(BikeLimits next) {
      app.updateBike((b) => b.limits = next);
      if (level != null && level != OverclockLevel.none) set(Overclock(app.policy!).level(level));
    }

    Future<void> allowMotor() async {
      if (await confirm(context, title: 'Allow full motor current?', body: motorCurrentRisk, yes: 'Allow')) {
        lift(limits.copyWith(allowFullMotorCurrent: true));
      }
    }

    Future<void> allowSpeed() async {
      if (await confirm(context, title: 'Allow more speed than ${app.refWord}?', body: overclockRisk, yes: 'Allow')) {
        lift(limits.copyWith(allowAboveStockSpeed: true));
      }
    }

    Future<void> enterBattery() async {
      final v = await askNumber(context, 'Continuous discharge rating', limits.batteryContinuousA, 'A',
          'The current the pack\'s protection board allows continuously. It is on the pack label or in its specification. Do not guess: too much current is how packs overheat.');
      if (v?.value != null) lift(limits.copyWith(batteryContinuousA: () => v!.value));
    }

    final moreMotor = !limits.allowFullMotorCurrent && open.phaseCeiling > pol.phaseCeiling;
    final moreSpeed = !limits.allowAboveStockSpeed && open.highSpeedCeiling > pol.highSpeedCeiling;
    final moreBattery = limits.batteryContinuousA == null && pol.controllerLineMax > pol.stockLine;

    Widget slider(OverclockPart part, {required String title, required String unit, required String none, String Function(double)? also, String? unlock, VoidCallback? onUnlock}) {
      final id = Overclock.idOf(part)!;
      final now = img.valueOf(id) ?? 0, ref = oc.reference(id), top = oc.ceiling(id);
      final low = math.min(now, ref);
      final step = part == OverclockPart.speed ? 100.0 : (pol.rangeFor(field(id))?.step ?? 1);
      final room = oc.hasRoom(part);
      return _Part(
        title: title,
        value: '${fmtInt(now)} $unit',
        gain: _gain(now, ref),
        raised: now > ref,
        note: room ? '${app.refName} ${fmtInt(ref)}, up to ${fmtInt(top)} $unit.${also?.call(now) ?? ''}' : (unlock == null ? none : '${app.refName} ${fmtInt(ref)} $unit.'),
        unlock: unlock,
        onUnlock: onUnlock,
        child: !room
            ? null
            : Slider(
                min: low,
                max: math.max(top, now),
                divisions: math.max(1, ((math.max(top, now) - low) / step).round()),
                value: now,
                onChanged: (v) => set(oc.at(part, (v - ref).abs() < step / 2 ? ref : (v / step).round() * step)),
              ),
      );
    }

    Widget boost(OverclockLevel l) {
      final values = oc.level(l), before = oc.level(OverclockLevel.values[l.index - 1]);
      double v(String id) => values[id] == null ? oc.reference(id) : field(id).decode(values[id]!);
      final speed = app.speedFor(v('high_speed'));
      return _Boost(
        name: switch (l) { OverclockLevel.small => 'Small boost', OverclockLevel.medium => 'Medium boost', _ => 'Big boost' },
        tagline: switch (l) { OverclockLevel.small => 'A little extra', OverclockLevel.medium => 'Stronger, warmer', _ => 'All it has, hottest' },
        facts: [
          '${fmtInt(v('phase_current'))} A motor',
          '${fmtInt(v('line_current'))} A battery',
          speed == null ? '${fmtInt(v('high_speed'))} RPM' : '${speed.round()} ${app.speedUnit}',
        ],
        // On a bike with next to no room two steps can come out the same.
        same: values.entries.every((e) => before[e.key] == e.value),
        selected: level == l,
        onBike: level == l && oc.levelOf(app.current!) == l,
        onTap: () => set(values),
      );
    }

    String speedNote(double rpm) {
      final v = app.speedFor(rpm);
      return v == null ? '' : ' About ${v.round()} ${app.speedUnit}.';
    }

    // Only the curve steps that differ on this bike are worth offering.
    final curves = <double>[];
    for (final s in const [0.0, 0.5, 1.0]) {
      final c = oc.curve(s);
      if (curves.isEmpty || c.entries.any((e) => oc.curve(curves.last)[e.key] != e.value)) curves.add(s);
    }
    final curveNow = curves.where((s) => oc.curve(s).entries.every((e) => img.rawOf(e.key) == e.value)).firstOrNull;
    final curveNames = {0.0: app.refName, 0.5: 'Raised', 1.0: 'High'};

    return SubPage(
      title: 'Overclock',
      bottom: Btn.primary(n == 0 ? 'Nothing changed yet' : 'Review $n change${n == 1 ? '' : 's'}', expand: true, onPressed: n == 0 ? null : () => ReviewPage.open(context)),
      children: [
        const SizedBox(height: 14),
        Text('Raises power above ${app.refWord}. Throttle feel, modes and braking stay as they are.', style: T.bodyDim),
        const SectionLabel('Pick a boost', top: 18),
        for (final l in const [OverclockLevel.small, OverclockLevel.medium, OverclockLevel.big])
          Padding(padding: const EdgeInsets.only(bottom: 8), child: boost(l)),
        if (moreMotor || moreSpeed || moreBattery)
          Text('Unlock a limit below and all three get stronger.', style: T.small.copyWith(color: C.faint)),
        if (level != OverclockLevel.none)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Btn('Back to ${app.refWord}', onPressed: () => set(oc.level(OverclockLevel.none))),
          ),
        const SectionLabel('Fine-tune it', top: 20),
        slider(
          OverclockPart.motor,
          title: 'Motor current',
          unit: 'A',
          none: 'Already at the most this bike allows.',
          also: (_) => ' More pull from low speed.',
          unlock: moreMotor ? 'Unlock up to ${fmtInt(open.phaseCeiling)} A' : null,
          onUnlock: allowMotor,
        ),
        slider(
          OverclockPart.battery,
          title: 'Battery current',
          unit: 'A',
          none: 'Already at the most this controller and battery allow.',
          also: (_) => ' More power once moving.',
          unlock: moreBattery ? 'Enter battery rating' : null,
          onUnlock: enterBattery,
        ),
        slider(
          OverclockPart.speed,
          title: 'Top speed',
          unit: 'RPM',
          none: 'Already at the most the motor and its limiter allow.',
          also: speedNote,
          unlock: moreSpeed ? 'Unlock up to ${fmtInt(open.highSpeedCeiling)} RPM' : null,
          onUnlock: allowSpeed,
        ),
        _Part(
          title: 'Pull near top speed',
          value: curveNow == null ? 'Custom' : curveNames[curveNow]!,
          raised: curveRpms.any((r) => (img.valueOf(powerCurveId(r)) ?? 0) > oc.reference(powerCurveId(r))),
          note: curves.length > 1
              ? 'Raises the power curve where the motor normally fades. This makes the most heat.'
              : (limits.allowAboveStockSpeed ? 'The power curve has no room left to raise.' : 'Raises the power curve where the motor normally fades.'),
          unlock: !limits.allowAboveStockSpeed ? 'Unlock' : null,
          onUnlock: allowSpeed,
          child: curves.length < 2
              ? null
              : Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Segmented<double>(
                    values: curves,
                    labels: [for (final s in curves) curveNames[s]!],
                    selected: curveNow,
                    onChanged: (s) => set(oc.curve(s)),
                  ),
                ),
        ),
        const SizedBox(height: 4),
        ValueListenableBuilder(
          valueListenable: app.live,
          builder: (context, t, _) {
            final limit = img.valueOf('motor_temp_limit');
            if (t != null && t.motorTempC == null) {
              return const Notice(
                kind: NoticeKind.warn,
                title: 'No motor temperature reading',
                body: 'The controller cannot tell when this motor is too hot, so it may not protect it. Stay on Small boost, keep runs short and feel the motor between them.',
              );
            }
            return Notice(
              kind: NoticeKind.warn,
              title: 'Heat is the limit',
              body: '${t?.motorTempC == null ? '' : 'The motor is at ${fmtNum(t!.motorTempC!, 0)} °C now. '}'
                  '${limit == null || limit <= 0 ? '' : 'The controller cuts power back at ${fmtNum(limit, 0)} °C, and Phase never changes that. '}'
                  'Start with Small boost, go up one at a time, keep runs short, and check the temperature after each.',
            );
          },
        ),
        const SectionLabel('All at once'),
        Text('The Overclock tune replaces the whole tune: every limit as high as you have unlocked, full power in every mode and a sharp throttle.', style: T.small),
        const SizedBox(height: 10),
        Btn('Load the Overclock tune', onPressed: () => choosePreset(context, app, presets.firstWhere((p) => p.id == 'overclock'))),
      ],
    );
  }

  static String _gain(double now, double ref) {
    if (ref <= 0) return '';
    final pct = ((now / ref - 1) * 100).round();
    return pct == 0 ? '' : '${pct > 0 ? '+' : '−'}${pct.abs()}%';
  }
}

class _Boost extends StatelessWidget {
  const _Boost({required this.name, required this.tagline, required this.facts, required this.same, required this.selected, required this.onBike, required this.onTap});
  final String name, tagline;
  final List<String> facts;
  final bool same, selected, onBike;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: same ? 0.5 : 1,
        child: Panel(
          border: selected ? C.accent : C.line,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          onTap: same ? null : onTap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(name, style: T.heading.copyWith(fontSize: 18)),
              const SizedBox(width: 10),
              Expanded(child: Text(tagline, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (onBike) const Tag('On the bike', color: C.ok) else if (selected) const Tag('Selected', color: C.accent),
            ]),
            const SizedBox(height: 10),
            if (same)
              Text('No extra room for this one yet', style: T.small.copyWith(fontSize: 13.5))
            else
              Row(children: [
                for (var i = 0; i < facts.length; i++) ...[
                  if (i > 0) Container(width: 1, height: 12, color: C.line, margin: const EdgeInsets.symmetric(horizontal: 10)),
                  Text(facts[i], style: T.small.copyWith(fontSize: 13.5)),
                ],
              ]),
          ]),
        ),
      );
}

class _Part extends StatelessWidget {
  const _Part({required this.title, required this.value, required this.note, required this.raised, this.gain = '', this.child, this.unlock, this.onUnlock});
  final String title, value, note, gain;
  final bool raised;
  final Widget? child;
  final String? unlock;
  final VoidCallback? onUnlock;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Panel(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Expanded(child: Text(title, style: T.strong.copyWith(fontSize: 16))),
              if (gain.isNotEmpty) Padding(padding: const EdgeInsets.only(right: 10), child: Text(gain, style: T.small.copyWith(color: raised ? C.accent : C.dim))),
              Text(value, style: T.num(22, color: raised ? C.accent : C.text)),
            ]),
            if (child != null) Padding(padding: const EdgeInsets.only(top: 6), child: child!),
            const SizedBox(height: 6),
            Text(note, style: T.small.copyWith(color: C.faint)),
            if (unlock != null)
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 2),
                child: Align(alignment: Alignment.centerLeft, child: Btn(unlock!, dense: true, icon: Icons.lock_open, onPressed: onUnlock)),
              ),
          ]),
        ),
      );
}

/// The way in, at the top of the Tune tab.
class OverclockCard extends StatelessWidget {
  const OverclockCard({super.key, required this.app, required this.locked});
  final AppState app;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final pol = app.policy, img = app.current, eff = app.effective;
    if (pol == null || img == null || eff == null) return const SizedBox.shrink();
    final oc = Overclock(pol);
    final onBike = oc.isRaised(img), drafted = !onBike && oc.isRaised(eff);
    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      onTap: locked ? null : () => OverclockPage.open(context),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Overclock', style: T.heading.copyWith(fontSize: 18)),
            const SizedBox(height: 4),
            Text('Small, medium or big boost', style: T.small),
          ]),
        ),
        const SizedBox(width: 8),
        if (onBike) const Tag('On the bike', color: C.ok) else if (drafted) const Tag('Not sent', color: C.accent),
        const Icon(Icons.chevron_right, color: C.dim),
      ]),
    );
  }
}
