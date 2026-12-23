import 'package:clock/clock.dart';
import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'bike_settings.dart';

/// The checks that stand between reading a controller and writing to it.
class SetupPage extends StatefulWidget {
  const SetupPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupPage()));

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  bool _matches = false;
  ApplyResult? _test;

  static Future<void> _report(AppState app) {
    final now = clock.now();
    final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    return app.services.share('phase-report-$stamp.json', app.diagnosticReport(), mime: 'application/json');
  }

  static const _compare = ['line_current', 'phase_current', 'high_speed', 'low_voltage', 'rated_voltage', 'pole_pairs'];

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final b = app.bike, stock = app.snapshotById(b?.stockSnapshotId);
    if (b == null || !app.connected || stock == null) {
      return const SubPage(title: 'Unlock tuning', children: [Empty(title: 'Not connected', body: 'Connect to the bike first.')]);
    }
    final problems = app.misreads;
    final odd = app.oddSettings;
    final verified = app.firmwareVerified;
    final crossOk = verified || b.crossChecked;
    final step = b.unlocked ? 5 : (problems.isNotEmpty ? 2 : (!crossOk ? 3 : 4));

    return SubPage(
      title: 'Unlock tuning',
      children: [
        const SizedBox(height: 16),
        Text(
          'Controller firmware differs between bikes. These checks confirm that Phase reads this one correctly '
          'and that a write lands where it should, before any setting is changed.',
          style: T.bodyDim,
        ),
        const SizedBox(height: 20),
        StepRow(
          n: 1,
          title: app.tunedElsewhere ? 'Old tune backed up' : 'Stock tune backed up',
          state: StepMark.done,
          child: Text(
              app.tunedElsewhere
                  ? 'Saved ${fmtDate(stock.time)}, exactly as the other app left it. It can always be put back.'
                  : 'Saved ${fmtDate(stock.time)}. It is the reference for every limit and can always be restored.',
              style: T.small),
        ),
        StepRow(
          n: 2,
          title: 'Settings read sensibly',
          state: problems.isEmpty ? StepMark.done : StepMark.failed,
          child: problems.isEmpty
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Current limits, voltage, speeds and throttle range agree with each other and with the battery.', style: T.small),
                  if (odd.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '${odd.length} setting${odd.length == 1 ? ' is' : 's are'} outside the range Phase works in, most likely set that way by another app. '
                      'Phase leaves ${odd.length == 1 ? 'it' : 'them'} exactly as ${odd.length == 1 ? 'it is' : 'they are'} and tunes the rest.',
                      style: T.small,
                    ),
                    const SizedBox(height: 6),
                    for (final o in odd.take(4)) Text('· ${o.text}', style: T.small.copyWith(color: C.faint)),
                    if (odd.length > 4) Text('· and ${odd.length - 4} more, listed under Tune, Advanced', style: T.small.copyWith(color: C.faint)),
                  ],
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Phase is not reading this controller the way the controller means it, so tuning stays locked. '
                      'Writing through a wrong reading would put values into the wrong settings.',
                      style: T.small.copyWith(color: C.danger)),
                  const SizedBox(height: 8),
                  for (final p in problems) Text('· $p', style: T.small),
                  const SizedBox(height: 10),
                  Btn('Share a report', dense: true, onPressed: () => _report(app)),
                  const SizedBox(height: 6),
                  Text('The report holds what the controller sent, so the cause can be found and fixed.', style: T.small.copyWith(color: C.faint)),
                ]),
        ),
        StepRow(
          n: 3,
          title: 'Compare with the official app',
          state: crossOk ? StepMark.done : (step == 3 ? StepMark.current : StepMark.waiting),
          child: verified
              ? Text('Not needed: firmware ${b.firmwareKey} has been written and checked on real hardware.', style: T.small)
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    'Firmware ${b.firmwareKey} has not been confirmed by anyone yet. Open the FarDriver app, read the controller, '
                    'and check these against what it shows.',
                    style: T.small,
                  ),
                  const SizedBox(height: 10),
                  Panel(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    color: C.bg,
                    child: Column(children: [
                      for (var i = 0; i < _compare.length; i++)
                        KV(field(_compare[i]).name, field(_compare[i]).format(stock.image[field(_compare[i]).addr] ?? 0),
                            mono: true, last: i == _compare.length - 1),
                    ]),
                  ),
                  if (!b.crossChecked && step == 3) ...[
                    const SizedBox(height: 12),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _matches = !_matches),
                      child: Row(children: [
                        Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: _matches ? C.accent : Colors.transparent,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: _matches ? C.accent : C.lineStrong),
                          ),
                          child: _matches ? const Icon(Icons.check, size: 15, color: C.accentInk) : null,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(child: Text('All six match the official app', style: T.body)),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    Btn('Confirm', dense: true, onPressed: _matches ? app.markCrossChecked : null),
                    const SizedBox(height: 6),
                    Text('If any differ, stop here. Phase would be changing the wrong settings.', style: T.small.copyWith(color: C.faint)),
                  ],
                ]),
        ),
        StepRow(
          n: 4,
          title: 'Write test',
          state: b.unlocked ? StepMark.done : (step == 4 ? StepMark.current : StepMark.waiting),
          last: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              b.unlocked
                  ? 'Passed. A value was changed in working memory, read back twice and restored.'
                  : 'Moves throttle pickup by one step in working memory, reads it back twice, then restores it. '
                      'Nothing is saved, and switching the bike off undoes it regardless. Keep the bike still.',
              style: T.small,
            ),
            if (_test != null && !_test!.ok)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Notice(kind: NoticeKind.danger, title: 'The test did not pass', body: _test!.message),
              ),
            if (!b.unlocked && step == 4) ...[
              const SizedBox(height: 12),
              Btn.primary('Run write test', dense: true, busy: app.working, onPressed: () async {
                final r = await app.runWriteTest();
                if (mounted) setState(() => _test = r);
              }),
            ],
          ]),
        ),
        if (problems.isEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Btn.quiet('Share a report of what was read', dense: true, onPressed: () => _report(app)),
          ),
        if (b.unlocked) ...[
          const SizedBox(height: 8),
          Notice(
            kind: NoticeKind.ok,
            title: 'Tuning is unlocked',
            body: b.limits.batteryContinuousA == null
                ? 'Current limits stay at ${app.refWord} until you enter your battery\'s rating in bike settings.'
                : 'Limits are set from ${app.referenceIsOldTune ? 'the old tune' : 'the stock tune'} and your battery rating.',
            actions: [
              Btn.primary('Done', dense: true, onPressed: () => Navigator.of(context).pop()),
              if (b.limits.batteryContinuousA == null) Btn('Bike settings', dense: true, onPressed: () => BikeSettingsPage.open(context)),
            ],
          ),
        ],
      ],
    );
  }
}
