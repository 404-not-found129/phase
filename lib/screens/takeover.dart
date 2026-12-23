import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/preset_text.dart';
import '../theme.dart';
import '../widgets.dart';
import 'bike_settings.dart';
import 'preset_choice.dart';
import 'review.dart';
import 'setup.dart';
import 'tune.dart';

/// For a bike that reached Phase already tuned with another app: keep a copy
/// of that tune, then write one of Phase's own over it.
class TakeoverPage extends StatefulWidget {
  const TakeoverPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TakeoverPage()));

  @override
  State<TakeoverPage> createState() => _TakeoverPageState();
}

class _TakeoverPageState extends State<TakeoverPage> {
  String? _fileProblem;

  static final _choices = presets.where((p) => p.id != 'stock').toList();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final b = app.bike, first = app.firstRead;
    if (b == null || !app.connected || first == null) {
      return const SubPage(title: 'Replace the old tune', children: [Empty(title: 'Not connected', body: 'Connect to the bike first.')]);
    }
    if (!app.tunedElsewhere) {
      return const SubPage(title: 'Replace the old tune', children: [
        Empty(title: 'Nothing to replace', body: 'This bike is marked as never tuned before. That can be changed under Service, Bike settings.'),
      ]);
    }

    final trial = app.trialActive;
    final replaced = !trial && !app.runningOldTune;
    final chosen = _choices.where((p) => app.presetState(p).selected).firstOrNull;
    final pending = app.pending.length;
    // 2 unlock, 3 choose, 4 apply, 5 save, 6 finished.
    final step = !b.unlocked ? 2 : (replaced ? 6 : (trial ? 5 : (pending > 0 ? 4 : 3)));
    StepMark mark(int n) => step > n ? StepMark.done : (step == n ? StepMark.current : StepMark.waiting);

    final heb = first.image.toHeb();
    final stamp = '${first.time.year}${first.time.month.toString().padLeft(2, '0')}${first.time.day.toString().padLeft(2, '0')}';

    return SubPage(
      title: 'Replace the old tune',
      children: [
        const SizedBox(height: 16),
        Text(
          'This bike was tuned with another app. Phase keeps a copy of that tune, then writes one of its own over every setting it manages.',
          style: T.bodyDim,
        ),
        const SizedBox(height: 20),
        StepRow(
          n: 1,
          title: 'Old tune backed up',
          state: StepMark.done,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Saved on this phone ${fmtDate(first.time)}. It can be put back at any time, from here or from Backups.', style: T.small),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (heb != null) Btn('Share a copy (.heb)', dense: true, onPressed: () => app.services.share('old-tune-$stamp.heb', heb)),
              if (heb != null)
                Btn('Save to phone', dense: true, onPressed: () async {
                  final ok = await app.services.saveAs('old-tune-$stamp.heb', heb);
                  if (ok && context.mounted) toast(context, 'Saved old-tune-$stamp.heb');
                }),
            ]),
            if (heb != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('A .heb file also loads in the FarDriver app, so the old tune can be restored without Phase.', style: T.small.copyWith(color: C.faint)),
              ),
          ]),
        ),
        StepRow(
          n: 2,
          title: b.unlocked ? 'Tuning unlocked' : 'Unlock tuning',
          state: mark(2),
          child: b.unlocked
              ? Text('Phase has checked that it reads and writes this controller correctly.', style: T.small)
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Before the first change, Phase checks that it reads this controller correctly and that a write lands where it should.', style: T.small),
                  const SizedBox(height: 10),
                  Btn.primary('Run the checks', dense: true, onPressed: () => SetupPage.open(context)),
                ]),
        ),
        StepRow(
          n: 3,
          title: 'Choose a Phase tune',
          state: step >= 4 ? StepMark.done : mark(3),
          child: step >= 5
              ? Text(trial ? 'Written to the bike as a trial.' : 'The bike runs ${app.tuneName}.', style: T.small)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _reference(context, app),
                  const SizedBox(height: 10),
                  IgnorePointer(
                    ignoring: step < 3,
                    child: Column(children: [
                      for (final g in PresetGroup.values) ...[
                        Align(alignment: Alignment.centerLeft, child: SectionLabel(g.title, top: 10)),
                        for (final p in _choices.where((p) => p.group == g))
                          Padding(padding: const EdgeInsets.only(bottom: 8), child: _Choice(app: app, preset: p)),
                      ],
                    ]),
                  ),
                  if (b.limits.batteryContinuousA == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(children: [
                        Expanded(
                          child: Text('Battery current stays where the bike ran before until your battery\'s rating is entered.', style: T.small.copyWith(color: C.faint)),
                        ),
                        Btn.quiet('Battery rating', dense: true, onPressed: () => BikeSettingsPage.open(context)),
                      ]),
                    ),
                ]),
        ),
        StepRow(
          n: 4,
          title: 'Put it on the bike',
          state: step >= 5 ? StepMark.done : mark(4),
          child: step >= 5
              ? Text('Every value was written, read back twice and matched.', style: T.small)
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    chosen == null
                        ? 'Pick a tune above first.'
                        : (pending == 0
                            ? 'The bike already holds exactly these settings, so there is nothing to write. Pick a different tune.'
                            : '$pending setting${pending == 1 ? '' : 's'} will change. Each one is written, read back twice and checked. Keep the bike still.'),
                    style: T.small,
                  ),
                  if (step == 4) ...[
                    const SizedBox(height: 10),
                    Btn.primary('Review and apply', dense: true, onPressed: () => ReviewPage.open(context)),
                  ],
                ]),
        ),
        StepRow(
          n: 5,
          title: 'Save it to the controller',
          state: step == 6 ? StepMark.done : mark(5),
          last: true,
          child: step == 6
              ? Text('Saved. The controller now holds ${app.tuneName} in place of the old tune.', style: T.small)
              : (trial
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('Until it is saved, switching the bike off brings the old tune back. Try it first if you like.', style: T.small),
                      const SizedBox(height: 10),
                      TrialBanner(app: app),
                    ])
                  : Text('Makes the new tune permanent, so it survives switching off. This is the step that takes the old tune off the bike.', style: T.small)),
        ),
        if (step == 6) ...[
          const SizedBox(height: 8),
          Notice(
            kind: NoticeKind.ok,
            title: 'The old tune is replaced',
            body: 'Switch the bike off and on once, then reconnect to check the new tune is still there. '
                'The old one stays in Backups if you ever want it back.',
            actions: [Btn.primary('Done', dense: true, onPressed: () => Navigator.of(context).pop())],
          ),
        ],
      ],
    );
  }

  /// What the Phase tunes are measured from, and the way to change that.
  Widget _reference(BuildContext context, AppState app) {
    final file = app.factoryFile;
    if (file != null) {
      return Notice(
        kind: NoticeKind.ok,
        title: 'Using your factory settings',
        body: '${file.label}. Phase\'s tunes are worked out from these, so nothing of the old tune is left in the settings Phase manages.',
        actions: [Btn.quiet('Stop using this file', dense: true, onPressed: app.clearFactoryFile)],
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
        'The other app\'s tune took the place of the factory settings on the controller, so Phase cannot see what those were. '
        'Its tunes start from the power and speeds the bike was already running, and never go above them unless you enter your battery\'s rating.',
        style: T.small,
      ),
      const SizedBox(height: 8),
      Btn('I have a settings file from before the tune', dense: true, onPressed: () => _pickFactory(context, app)),
      if (_fileProblem != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(_fileProblem!, style: T.small.copyWith(color: C.warn))),
    ]);
  }

  Future<void> _pickFactory(BuildContext context, AppState app) async {
    final picked = await app.services.pickFile();
    if (picked == null || !context.mounted) return;
    final check = app.checkFactoryFile(picked.$1, picked.$2);
    if (!check.ok) return setState(() => _fileProblem = check.problem);
    setState(() => _fileProblem = null);

    const shown = ['line_current', 'phase_current', 'high_speed', 'throttle_accel'];
    final first = app.firstRead!.image;
    final ok = await showSheet<bool>(
      context,
      (context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Use this as the factory tune?', style: T.heading),
        const SizedBox(height: 6),
        Text(
          '${check.name} differs from the old tune in ${check.changes.length} setting${check.changes.length == 1 ? '' : 's'} Phase can change. '
          'Check these look like the bike before it was tuned.',
          style: T.bodyDim,
        ),
        const SizedBox(height: 12),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          color: C.bg,
          child: Column(children: [
            for (var i = 0; i < shown.length; i++)
              KV(field(shown[i]).name, '${first.rawOf(shown[i]) == null ? '–' : field(shown[i]).formatRaw(first.rawOf(shown[i])!)}  →  '
                  '${field(shown[i]).formatRaw(check.image!.rawOf(shown[i])!)}', mono: true, last: i == shown.length - 1),
          ]),
        ),
        const SizedBox(height: 8),
        Text('Old tune on the left, the file on the right.', style: T.small.copyWith(color: C.faint)),
        if (check.readOnlyDiffs > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${check.readOnlyDiffs} read-only setting${check.readOnlyDiffs == 1 ? '' : 's'} also differ. Phase leaves those as they are on the bike.',
              style: T.small.copyWith(color: C.warn),
            ),
          ),
        const SizedBox(height: 16),
        Btn.primary('Use it', onPressed: () => Navigator.pop(context, true)),
        const SizedBox(height: 8),
        Btn('Cancel', onPressed: () => Navigator.pop(context, false)),
      ]),
    );
    if (ok == true) await app.useFactoryFile(check);
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.app, required this.preset});
  final AppState app;
  final Preset preset;

  @override
  Widget build(BuildContext context) {
    final r = app.resolve(preset);
    final state = app.presetState(preset);
    final text = presetText(preset, oldTune: app.referenceIsOldTune);
    final gates = app.gatesFor(preset);
    final heldBack = gates.speed || gates.motor || gates.battery;
    double v(String id) {
      final f = field(id);
      final raw = r?.draft[id] ?? app.stock?.raw(f);
      return raw == null ? 0 : f.decode(raw);
    }

    final speed = app.speedFor(v('high_speed'));
    final facts = [
      '${fmtNum(v('line_current'), 0)} A battery',
      '${fmtNum(v('phase_current'), 0)} A motor',
      speed == null ? '${fmtInt(v('high_speed'))} RPM' : '${speed.round()} ${app.speedUnit}',
    ];
    return Panel(
      color: C.bg,
      border: state.selected ? C.accent : C.line,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      onTap: () => choosePreset(context, app, preset),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(text.name, style: T.strong.copyWith(fontSize: 16)),
          const SizedBox(width: 10),
          Expanded(child: Text(text.tagline, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (state.selected)
            const Tag('Selected', color: C.accent)
          else if (heldBack)
            const Tag('Can go further')
          else if (state.onBike)
            const Tag('Same as old'),
        ]),
        const SizedBox(height: 8),
        Text(facts.join('   ·   '), style: T.small.copyWith(fontSize: 13)),
        if (state.selected) ...[
          const SizedBox(height: 8),
          Text(text.description, style: T.small),
          for (final note in r?.notes ?? const <String>[]) Padding(padding: const EdgeInsets.only(top: 6), child: Text(note, style: T.small.copyWith(color: C.warn))),
        ],
      ]),
    );
  }
}
