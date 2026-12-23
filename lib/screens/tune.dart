import 'dart:math' as math;

import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/limits_text.dart';
import '../core/preset_text.dart';
import '../theme.dart';
import '../widgets.dart';
import 'overclock.dart';
import 'preset_choice.dart';
import 'review.dart';
import 'setup.dart';
import 'shell.dart';
import 'takeover.dart';
import 'tune_advanced.dart';

class TuneScreen extends StatelessWidget {
  const TuneScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!app.connected || app.current == null) {
      return TabBody(children: [
        const TabHeader('Tune'),
        Empty(
          title: 'Connect a bike to tune it',
          body: 'Settings are read from the controller, so there is nothing to edit until a bike is connected.',
          actions: [
            Btn.primary('Go to garage', onPressed: () => Tabs.open(context, Tabs.garage)),
            if (!app.connecting) Btn('Open the demo bike', onPressed: () => app.connect(app.demoBike())),
          ],
        ),
      ]);
    }
    final locked = !app.canWrite;
    final advanced = app.settings.advanced;
    final n = app.pending.length;

    return TabBody(
      bottom: n == 0 ? null : _DraftBar(app: app, count: n),
      children: [
        const TabHeader('Tune'),
        Segmented<bool>(
          values: const [false, true],
          labels: const ['Basic', 'Advanced'],
          selected: advanced,
          onChanged: app.setAdvanced,
        ),
        const SizedBox(height: 12),
        if (app.trialActive) Padding(padding: const EdgeInsets.only(bottom: 12), child: TrialBanner(app: app)),
        if (locked)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Notice(
              title: 'Tuning is locked',
              body: 'Everything below is read from the bike and can be looked at. To change anything, run the checks first.',
              actions: [Btn('Unlock tuning', dense: true, onPressed: () => SetupPage.open(context))],
            ),
          ),
        if (advanced) ...advancedTune(context, app, locked: locked) else ..._basic(context, app, locked: locked),
      ],
    );
  }

  List<Widget> _basic(BuildContext context, AppState app, {required bool locked}) {
    final pol = app.policy;
    if (pol == null) return const [];
    final picks = [for (final id in app.bike?.kind.picks ?? const <String>[]) presets.firstWhere((p) => p.id == id)];
    return [
      if (app.runningOldTune && !locked)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Notice(
            title: 'Running the tune from the other app',
            body: 'It is backed up on this phone. Pick a Phase tune below, or be walked through replacing it step by step.',
            actions: [Btn('Replace the old tune', dense: true, onPressed: () => TakeoverPage.open(context))],
          ),
        ),
      Padding(padding: const EdgeInsets.only(top: 8), child: OverclockCard(app: app, locked: locked)),
      if (picks.isNotEmpty) ...[
        SectionLabel('Picked for the ${app.bike!.kind.label}', top: 20),
        for (final p in picks) Padding(padding: const EdgeInsets.only(bottom: 8), child: _PresetCard(app: app, preset: p, locked: locked)),
        Text('Chosen for this type of bike and worked out from the settings on yours. They have not been test-ridden, so start gently.', style: T.small.copyWith(color: C.faint)),
      ],
      for (final g in PresetGroup.values) ...[
        SectionLabel(g.title, top: 20),
        for (final p in presets.where((p) => p.group == g && !picks.contains(p) && p.id != 'overclock'))
          Padding(padding: const EdgeInsets.only(bottom: 8), child: _PresetCard(app: app, preset: p, locked: locked)),
      ],
      const SectionLabel('Adjust by hand'),
      IgnorePointer(
        ignoring: locked,
        child: Opacity(
          opacity: locked ? 0.5 : 1,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _Power(app: app, pol: pol),
            const SizedBox(height: 8),
            _Feel(app: app, pol: pol),
            const SizedBox(height: 8),
            _TopSpeed(app: app, pol: pol),
            const SizedBox(height: 8),
            _Regen(app: app, pol: pol),
          ]),
        ),
      ),
      const SizedBox(height: 14),
      Text('Every setting, the power curve and the speed modes are under Advanced.', style: T.small.copyWith(color: C.faint)),
    ];
  }
}

/// Shown while the controller is running settings that are not saved in it.
class TrialBanner extends StatelessWidget {
  const TrialBanner({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final n = app.bike?.trialBaseline?.length ?? 0;
    return Notice(
      rule: C.accent,
      title: 'Trial tune running',
      body: '$n setting${n == 1 ? '' : 's'} changed and not saved. Try it out. Switching the bike off brings the saved tune back.',
      actions: [
        Btn.primary('Save to controller', dense: true, busy: app.working, onPressed: () => _save(context)),
        Btn('Revert', dense: true, onPressed: app.working ? null : () => _revert(context)),
      ],
    );
  }

  Future<void> _save(BuildContext context) async {
    final ok = await confirm(context,
        title: 'Save this tune to the controller?',
        body: 'It becomes permanent and survives switching off. Your ${app.tunedElsewhere ? 'old tune' : 'stock tune'} stays in Backups and can be put back at any time.',
        yes: 'Save');
    if (!ok || !context.mounted) return;
    final r = await app.saveTrial();
    if (!context.mounted) return;
    if (r.ok) {
      toast(context, 'Saved. Switch the bike off and on once to confirm it stuck.');
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Not saved'),
          content: Text(r.message),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          actions: [Btn('OK', dense: true, onPressed: () => Navigator.pop(context))],
        ),
      );
    }
  }

  Future<void> _revert(BuildContext context) async {
    final r = await app.revertTrial();
    if (!context.mounted) return;
    toast(context, r.ok ? 'Back to the saved tune.' : 'Could not revert: ${r.message} Switching the bike off and on also restores it.');
  }
}

class _DraftBar extends StatelessWidget {
  const _DraftBar({required this.app, required this.count});
  final AppState app;
  final int count;

  @override
  Widget build(BuildContext context) {
    final bad = app.violations.isNotEmpty;
    return Container(
      decoration: const BoxDecoration(color: C.raised, border: Border(top: BorderSide(color: C.lineStrong))),
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('$count change${count == 1 ? '' : 's'} not sent', style: T.strong),
            Text(bad ? 'Needs attention before it can be applied' : (app.draftLabel ?? 'Edited by hand'),
                style: T.small.copyWith(color: bad ? C.danger : C.dim), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
        Btn.quiet('Discard', dense: true, onPressed: app.clearDraft),
        const SizedBox(width: 4),
        Btn.primary('Review', dense: true, onPressed: () => ReviewPage.open(context)),
      ]),
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({required this.app, required this.preset, required this.locked});
  final AppState app;
  final Preset preset;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final r = app.resolve(preset);
    final state = app.presetState(preset);
    final stock = app.stock;
    final text = presetText(preset, oldTune: app.referenceIsOldTune);
    final gates = app.gatesFor(preset);
    final heldBack = gates.speed || gates.motor || gates.battery;
    double v(String id) {
      final f = field(id);
      final raw = r?.draft[id] ?? stock?.raw(f);
      return raw == null ? 0 : f.decode(raw);
    }

    final speed = app.speedFor(v('high_speed'));
    final facts = [
      '${fmtNum(v('line_current'), 0)} A battery',
      '${fmtNum(v('phase_current'), 0)} A motor',
      speed == null ? '${fmtInt(v('high_speed'))} RPM' : '${speed.round()} ${app.speedUnit}',
    ];
    return Panel(
      border: state.selected ? C.accent : C.line,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      onTap: locked
          ? null
          : () {
              if (state.onBike && app.draft.isEmpty && !heldBack) {
                toast(context, 'The bike is already running ${text.name}.');
                return;
              }
              choosePreset(context, app, preset);
            },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(text.name, style: T.heading.copyWith(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(child: Text(text.tagline, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (state.selected)
            const Tag('Selected', color: C.accent)
          else if (heldBack)
            const Tag('Can go further')
          else if (state.onBike)
            const Tag('On the bike', color: C.ok),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          for (var i = 0; i < facts.length; i++) ...[
            if (i > 0) Container(width: 1, height: 12, color: C.line, margin: const EdgeInsets.symmetric(horizontal: 10)),
            Text(facts[i], style: T.small.copyWith(fontSize: 13.5)),
          ],
        ]),
        if (state.selected) ...[
          const SizedBox(height: 10),
          Text(text.description, style: T.small),
          for (final note in r?.notes ?? const <String>[]) Padding(padding: const EdgeInsets.only(top: 6), child: Text(note, style: T.small.copyWith(color: C.warn))),
        ],
      ]),
    );
  }
}

class _Control extends StatelessWidget {
  const _Control({required this.title, required this.value, required this.child, this.sub, this.changed = false});
  final String title;
  final String value;
  final String? sub;
  final Widget child;
  final bool changed;

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Expanded(child: Text(title, style: T.strong.copyWith(fontSize: 16))),
            Text(value, style: T.num(24, color: changed ? C.accent : C.text)),
          ]),
          const SizedBox(height: 6),
          child,
          if (sub != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(sub!, style: T.small.copyWith(color: C.faint))),
        ]),
      );
}

class _Power extends StatelessWidget {
  const _Power({required this.app, required this.pol});
  final AppState app;
  final Policy pol;

  @override
  Widget build(BuildContext context) {
    final lr = pol.rangeFor(field('line_current')), pr = pol.rangeFor(field('phase_current'));
    if (lr == null || pr == null) return const SizedBox.shrink();
    final line = app.valueNow('line_current').clamp(lr.min, lr.max).toDouble();
    final pct = pol.stockLine <= 0 ? 100 : line / pol.stockLine * 100;
    final volts = app.live.value?.volts ?? app.identity?.hwVolts ?? 0;
    final why = lineCeilingWhy(pol, ref: app.refWord);
    return _Control(
      title: 'Power',
      value: '${pct.round()}%',
      changed: app.isDrafted('line_current'),
      sub: '${fmtNum(line, 0)} A from the battery, about ${fmtNum(line * volts / 1000, 1)} kW.  $why',
      child: Slider(
        min: lr.min,
        max: math.max(lr.max, lr.min + 1),
        divisions: math.max(1, (lr.max - lr.min).round()),
        value: line,
        onChanged: (v) => _set(v.roundToDouble(), lr, pr),
      ),
    );
  }

  void _set(double line, Range lr, Range pr) {
    final stock = pol.factory;
    final p = line / pol.stockLine;
    final double phase, boostLine, boostPhase;
    if (p <= 1) {
      // Motor current is cut less than battery current, so the bike still
      // pulls away cleanly at low power.
      final k = 0.6 + 0.4 * p;
      phase = pol.stockPhase * k;
      boostLine = math.max(line, pol.stockBoostLine * p);
      boostPhase = math.max(phase, pol.stockBoostPhase * k);
    } else {
      final top = lr.max / pol.stockLine;
      final k = top <= 1 ? 0.0 : (p - 1) / (top - 1);
      phase = pol.stockPhase + (pr.max - pol.stockPhase) * k;
      boostLine = math.max(line, pol.stockBoostLine);
      boostPhase = math.max(phase, pol.stockBoostPhase);
    }
    double snap(double v, double step) => (v / step).round() * step;
    int enc(String id, double v) {
      final f = field(id);
      final r = pol.rangeFor(f);
      final stockRaw = stock.raw(f)!;
      final want = f.encode(r == null ? v : r.clamp(snap(v, f.edit!.step)));
      return (v - f.decode(stockRaw)).abs() < f.edit!.step / 2 ? stockRaw : want;
    }

    app.setDraftMany({
      'line_current': enc('line_current', line),
      'phase_current': enc('phase_current', phase),
      'boost_line': enc('boost_line', boostLine),
      'boost_phase': enc('boost_phase', boostPhase),
    });
  }
}

class _Feel extends StatelessWidget {
  const _Feel({required this.app, required this.pol});
  final AppState app;
  final Policy pol;

  static const _soft = 24.0, _sharp = 96.0;

  @override
  Widget build(BuildContext context) {
    final accel = app.valueNow('throttle_accel');
    final profile = app.rawNow(field('throttle_profile'));
    final stockAccel = pol.factory.valueOf('throttle_accel') ?? 48;
    final stockProfile = pol.factory.rawOf('throttle_profile') ?? 0;
    final int? sel = (profile == stockProfile && accel == stockAccel)
        ? 1
        : (profile == 0 && accel <= stockAccel)
            ? 0
            : (profile == 1 && accel >= stockAccel)
                ? 2
                : null;
    final names = {for (final o in field('throttle_profile').edit!.options!) o.raw: o.label};
    return _Control(
      title: 'Throttle feel',
      value: sel == null ? 'Custom' : ['Soft', app.refName, 'Sharp'][sel],
      changed: app.isDrafted('throttle_accel') || app.isDrafted('throttle_profile'),
      sub: '${names[profile] ?? 'Unknown'} curve, pickup ${accel.round()}. Changes how the throttle responds, not how much power there is.',
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Segmented<int>(
          values: const [0, 1, 2],
          labels: ['Soft', app.refName, 'Sharp'],
          selected: sel,
          onChanged: (i) {
            final f = field('throttle_accel');
            app.setDraftMany(switch (i) {
              0 => {'throttle_profile': 0, 'throttle_accel': f.encode(math.min(stockAccel, _soft))},
              1 => {'throttle_profile': stockProfile, 'throttle_accel': f.encode(stockAccel)},
              _ => {'throttle_profile': 1, 'throttle_accel': f.encode(math.max(stockAccel, _sharp))},
            });
          },
        ),
      ),
    );
  }
}

class _TopSpeed extends StatelessWidget {
  const _TopSpeed({required this.app, required this.pol});
  final AppState app;
  final Policy pol;

  @override
  Widget build(BuildContext context) {
    final f = field('high_speed');
    final r = pol.rangeFor(f);
    if (r == null) return const SizedBox.shrink();
    final floor = math.min(r.max, math.max(r.min, (pol.stockHighSpeed * 0.4 / 100).ceil() * 100.0));
    final rpm = app.valueNow('high_speed').clamp(floor, r.max).toDouble();
    final speed = app.speedFor(rpm);
    final atStockCap = r.max <= pol.stockHighSpeed;
    return _Control(
      title: 'Top speed',
      value: speed == null ? '${fmtInt(rpm)} RPM' : '${speed.round()} ${app.speedUnit}',
      changed: app.isDrafted('high_speed'),
      sub: '${speed == null ? '' : '${fmtInt(rpm)} motor RPM in the fastest mode. '}'
          '${atStockCap ? 'Capped at ${app.refWord}. Going faster is an opt-in under bike settings.' : 'Above ${fmtInt(pol.stockHighSpeed)} RPM is beyond ${app.refWord}.'}',
      child: Slider(
        min: floor,
        max: math.max(r.max, floor + 100),
        divisions: math.max(1, ((r.max - floor) / 100).round()),
        value: rpm,
        onChanged: (v) => app.setDraftValue('high_speed', (v / 100).round() * 100.0),
      ),
    );
  }
}

class _Regen extends StatelessWidget {
  const _Regen({required this.app, required this.pol});
  final AppState app;
  final Policy pol;

  @override
  Widget build(BuildContext context) {
    final rn = pol.rangeFor(field('regen_normal')), rm = pol.rangeFor(field('regen_max'));
    if (rn == null || rm == null) return const SizedBox.shrink();
    final mode = app.rawNow(field('regen_mode'));
    final normal = app.valueNow('regen_normal'), peak = app.valueNow('regen_max');
    final light = (rn.clamp(3), rm.clamp(5)), medium = (rn.clamp(6), rm.clamp(8));
    final int? sel = mode == 1
        ? 0
        : (mode == 2 && normal == light.$1 && peak == light.$2)
            ? 1
            : (mode == 2 && normal == medium.$1 && peak == medium.$2)
                ? 2
                : null;
    return _Control(
      title: 'Regen braking',
      value: sel == null ? 'Custom' : const ['Off', 'Light', 'Medium'][sel],
      changed: app.isDrafted('regen_mode') || app.isDrafted('regen_normal') || app.isDrafted('regen_max'),
      sub: mode == 1
          ? 'The motor does not brake. Only the brake levers slow the bike.'
          : 'The motor helps slow the bike while a brake lever is pulled, feeding up to ${fmtNum(peak, 0)} A back into the battery.',
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Segmented<int>(
          values: const [0, 1, 2],
          labels: const ['Off', 'Light', 'Medium'],
          selected: sel,
          onChanged: (i) {
            final fn = field('regen_normal'), fm = field('regen_max');
            app.setDraftMany(switch (i) {
              0 => {'regen_mode': 1},
              1 => {'regen_mode': 2, 'regen_normal': fn.encode(light.$1), 'regen_max': fm.encode(light.$2)},
              _ => {'regen_mode': 2, 'regen_normal': fn.encode(medium.$1), 'regen_max': fm.encode(medium.$2)},
            });
          },
        ),
      ),
    );
  }
}
