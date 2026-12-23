import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'shell.dart';
import 'tune.dart';

/// Last look before anything is sent to the bike.
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ReviewPage()));

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  bool _working = false;
  int _done = 0, _total = 0;
  ApplyResult? _result;
  String? _label;

  Future<void> _apply(AppState app) async {
    setState(() {
      _working = true;
      _done = 0;
      _total = 0;
      _label = app.draftLabel;
    });
    final r = await app.applyDraft(onProgress: (d, t) {
      if (mounted) {
        setState(() {
          _done = d;
          _total = t;
        });
      }
    });
    if (mounted) {
      setState(() {
        _working = false;
        _result = r;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final r = _result;
    if (r != null) return _outcome(context, app, r);

    final set = app.pending;
    final bad = app.violations;
    final raisesPower = set.changes.any((c) => c.field.edit?.tier == Tier.power && c.increases);

    return SubPage(
      title: 'Review changes',
      bottom: _working
          ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(
                _total == 0 || _done < _total ? 'Writing and reading back  $_done of $_total' : 'Watching the controller for faults',
                style: T.strong,
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(value: _total == 0 || _done >= _total ? null : _done / _total, minHeight: 3),
              ),
              const SizedBox(height: 8),
            ])
          : Ticker(
              every: const Duration(milliseconds: 400),
              builder: (context) {
                final ready = _checks(app).every((c) => c.$2);
                return HoldButton(
                  label: 'Hold to apply as a trial',
                  enabled: ready && bad.isEmpty && !set.isEmpty && app.canWrite,
                  onDone: () => _apply(app),
                );
              },
            ),
      children: [
        const SizedBox(height: 14),
        Text(
          'These go to the controller\'s working memory. The bike runs them straight away, but nothing is stored until you choose Save, '
          'and switching the bike off undoes them.',
          style: T.bodyDim,
        ),
        for (final v in bad) Padding(padding: const EdgeInsets.only(top: 10), child: Notice(kind: NoticeKind.danger, title: 'Not allowed', body: v)),
        if (raisesPower && bad.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Notice(
              kind: NoticeKind.warn,
              title: 'This raises current',
              body: 'More current means more heat in the battery, motor and controller. Keep an eye on temperatures on the first rides.',
            ),
          ),
        for (final n in app.draftNotes) Padding(padding: const EdgeInsets.only(top: 10), child: Notice(body: n)),
        SectionLabel('${set.length} change${set.length == 1 ? '' : 's'}${app.draftLabel == null ? '' : '  ·  ${app.draftLabel}'}'),
        if (set.isEmpty)
          const Text('Nothing to send.', style: T.bodyDim)
        else
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(children: [for (var i = 0; i < set.changes.length; i++) _ChangeRow(set.changes[i], last: i == set.changes.length - 1)]),
          ),
        const SectionLabel('Before it can be sent'),
        Ticker(
          every: const Duration(milliseconds: 400),
          builder: (context) => Panel(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(children: [
              for (final c in _checks(app))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(children: [
                    Icon(c.$2 ? Icons.check : Icons.close, size: 17, color: c.$2 ? C.ok : C.danger),
                    const SizedBox(width: 10),
                    Expanded(child: Text(c.$1, style: T.body)),
                  ]),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Text('Have the bike on a stand or held still, throttle closed. A backup is taken automatically first.', style: T.small.copyWith(color: C.faint)),
      ],
    );
  }

  List<(String, bool)> _checks(AppState app) {
    final t = app.live.value;
    return [
      ('Live data is arriving', app.connected && !app.stale && t != null),
      ('The wheel is stopped', t != null && !t.moving),
      ('No faults are showing', t != null && t.faultBits == 0),
    ];
  }

  Widget _outcome(BuildContext context, AppState app, ApplyResult r) {
    if (r.outcome == ApplyOutcome.applied) {
      return SubPage(
        title: 'Applied',
        bottom: Row(children: [
          Expanded(child: Btn('Watch live data', onPressed: () => Tabs.open(context, Tabs.live))),
          const SizedBox(width: 8),
          Expanded(child: Btn.primary('Done', onPressed: () => Navigator.of(context).pop())),
        ]),
        children: [
          const SizedBox(height: 28),
          Align(alignment: Alignment.centerLeft, child: Container(width: 28, height: 3, color: C.ok)),
          const SizedBox(height: 18),
          Text('${_label ?? 'Your changes'} ${_label == null ? 'are' : 'is'} running as a trial', style: T.title),
          const SizedBox(height: 10),
          Text(
            'Every value was written, read back twice and matched, and the controller raised no fault afterwards.',
            style: T.bodyDim,
          ),
          const SizedBox(height: 20),
          if (app.trialActive) TrialBanner(app: app),
          if (r.brakeOn)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Notice(body: 'The brake signal was on while checking. That is fine, but release the levers before saving.'),
            ),
          const SectionLabel('What to do next'),
          const _Next('1', 'Ride it somewhere safe and see how it feels.'),
          const _Next('2', 'Happy with it? Come back and press Save to controller.'),
          const _Next('3', 'Not happy? Press Revert, or just switch the bike off and on.'),
        ],
      );
    }
    final title = switch (r.outcome) {
      ApplyOutcome.refused => 'Nothing was sent',
      ApplyOutcome.writeFailed => 'A value did not read back',
      ApplyOutcome.faulted => 'The controller raised a fault',
      _ => 'Nothing to do',
    };
    return SubPage(
      title: 'Not applied',
      bottom: Btn('Back', expand: true, onPressed: () => setState(() => _result = null)),
      children: [
        const SizedBox(height: 28),
        Align(alignment: Alignment.centerLeft, child: Container(width: 28, height: 3, color: C.danger)),
        const SizedBox(height: 18),
        Text(title, style: T.title),
        const SizedBox(height: 10),
        Text(r.message, style: T.bodyDim),
        const SizedBox(height: 16),
        if (r.outcome != ApplyOutcome.refused)
          Notice(
            kind: r.reverted ? NoticeKind.ok : NoticeKind.danger,
            title: r.reverted ? 'Everything was put back' : 'Some values could not be put back',
            body: r.reverted
                ? 'The controller is running what it was running before.'
                : 'Switch the bike off and on. That restores the saved settings, because nothing here was saved.',
          ),
        for (final f in r.faults)
          Padding(padding: const EdgeInsets.only(top: 10), child: Notice(kind: NoticeKind.danger, title: 'Fault ${f.code}: ${f.title}', body: f.advice)),
      ],
    );
  }
}

class _Next extends StatelessWidget {
  const _Next(this.n, this.text);
  final String n;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 22, child: Text(n, style: T.num(18, color: C.faint))),
          Expanded(child: Text(text, style: T.body)),
        ]),
      );
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow(this.c, {required this.last});
  final Change c;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final numeric = c.field.edit?.options == null;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
      child: Row(children: [
        Expanded(child: Text(c.field.name, style: T.body)),
        const SizedBox(width: 10),
        Text(c.field.formatRaw(c.from), style: T.mono.copyWith(color: C.faint, fontSize: 13)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Icon(numeric ? (c.increases ? Icons.north_east : Icons.south_east) : Icons.east, size: 14, color: C.dim),
        ),
        Text(c.field.formatRaw(c.to), style: T.mono.copyWith(color: C.accent, fontSize: 13, fontWeight: FontWeight.w500)),
      ]),
    );
  }
}
