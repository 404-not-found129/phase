import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/radio.dart';
import '../theme.dart';
import '../widgets.dart';
import 'setup.dart';
import 'shell.dart';
import 'takeover.dart';
import 'updates.dart';

class GarageScreen extends StatelessWidget {
  const GarageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final active = app.connected || app.connecting ? app.bike : null;
    final others = app.bikes.where((b) => b != active).toList();
    final hasDemo = app.bikes.any((b) => b.demo);

    return TabBody(children: [
      const TabHeader('Garage'),
      if (active == null) UpdateNotice(app: app),
      if (app.conn == Conn.failed)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Notice(
            kind: NoticeKind.danger,
            title: 'Could not connect',
            body: app.connMessage,
            actions: [
              if (app.bike != null && app.bikes.contains(app.bike)) Btn('Try again', dense: true, onPressed: () => app.connect(app.bike!)),
              Btn.quiet('Dismiss', dense: true, onPressed: app.disconnect),
            ],
          ),
        ),
      if (app.connecting) _Connecting(app: app),
      if (app.connected) _ActiveBike(app: app),
      if (others.isNotEmpty) ...[
        SectionLabel(active == null ? 'Your bikes' : 'Other bikes', top: active == null ? 6 : 28),
        Panel(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (var i = 0; i < others.length; i++) _BikeRow(bike: others[i], last: i == others.length - 1),
          ]),
        ),
      ] else if (active == null)
        const Empty(
          title: 'No bikes yet',
          body: 'Switch the bike on with the Bluetooth dongle plugged into the controller, then add it here. '
              'Or open the demo bike to look around without any hardware.',
        ),
      const SizedBox(height: 18),
      Btn('Add a bike', kind: active == null ? BtnKind.primary : BtnKind.secondary, icon: Icons.add, expand: true, onPressed: app.connecting ? null : () => _add(context)),
      if (!hasDemo) ...[
        const SizedBox(height: 10),
        Btn('Open the demo bike', expand: true, onPressed: app.connecting ? null : () => app.connect(app.demoBike())),
      ],
      const SectionLabel('Before you ride'),
      const Notice(
        kind: NoticeKind.warn,
        title: 'Take the dongle out first',
        body: 'With the dongle plugged in, some bikes ignore the gear switch or show an error when ridden. '
            'Switch the bike off, unplug the dongle, then switch back on.',
      ),
    ]);
  }

  static Future<void> _add(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddBikePage()));
}

class _Connecting extends StatelessWidget {
  const _Connecting({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final step = switch (app.conn) { Conn.searching => 0, Conn.connecting => 1, _ => 2 };
    final demo = app.bike?.demo ?? false;
    final steps = [
      demo ? 'Starting the simulated controller' : 'Looking for ${app.bike?.advertisedName ?? 'the dongle'}',
      'Opening the link',
      'Reading settings',
    ];
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(app.bike?.name ?? 'Connecting', style: T.heading),
        const SizedBox(height: 14),
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(children: [
              SizedBox(
                width: 18,
                child: i < step
                    ? const Icon(Icons.check, size: 16, color: C.ok)
                    : (i == step
                        ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Padding(padding: EdgeInsets.only(left: 4), child: Dot(C.lineStrong, size: 6))),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(steps[i], style: i <= step ? T.body : T.bodyDim.copyWith(color: C.faint))),
              if (i == 2 && step == 2) Text('${(app.readProgress * 100).round()}%', style: T.num(17, color: C.dim)),
            ]),
          ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(value: step == 2 ? app.readProgress.clamp(0.02, 1.0) : null, minHeight: 3),
        ),
        const SizedBox(height: 14),
        Align(alignment: Alignment.centerLeft, child: Btn.quiet('Cancel', dense: true, onPressed: app.disconnect)),
      ]),
    );
  }
}

class _ActiveBike extends StatelessWidget {
  const _ActiveBike({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final b = app.bike!, id = app.identity;
    final plate = Nameplate.parse(b.advertisedName);
    final tune = app.tuneName;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Panel(
        padding: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(child: Text(b.name, style: T.title.copyWith(fontSize: 22), maxLines: 1, overflow: TextOverflow.ellipsis)),
                    if (b.demo) const Padding(padding: EdgeInsets.only(left: 10), child: Tag('Simulated')),
                  ]),
                  const SizedBox(height: 5),
                  Text(
                    [
                      if (plate != null) '${plate.volts} V ${plate.amps} A controller' else b.advertisedName,
                      if (id != null) 'firmware ${id.firmwareKey}',
                    ].join('  ·  '),
                    style: T.small,
                  ),
                ]),
              ),
              _BikeMenu(bike: b),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: ValueListenableBuilder<Telemetry?>(
              valueListenable: app.live,
              builder: (context, t, _) => Row(children: [
                _Stat('Battery', t == null ? '–' : fmtNum(t.volts), 'V'),
                _Stat('Controller', t?.controllerTempC == null ? '–' : fmtNum(t!.controllerTempC!, 0), '°C'),
                _Stat('Tune', tune, '', small: true),
              ]),
            ),
          ),
          const Divider(height: 1, thickness: 1, color: C.line),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Expanded(child: Btn.primary('Tune', dense: true, onPressed: () => Tabs.open(context, Tabs.tune))),
              const SizedBox(width: 8),
              Expanded(child: Btn('Live data', dense: true, onPressed: () => Tabs.open(context, Tabs.live))),
              const SizedBox(width: 8),
              Btn.quiet('Disconnect', dense: true, onPressed: app.disconnect),
            ]),
          ),
        ]),
      ),
      if (app.connWarning != null)
        Padding(padding: const EdgeInsets.only(top: 10), child: Notice(kind: NoticeKind.warn, title: 'Check the controller', body: app.connWarning)),
      if (!b.demo && b.origin == Origin.unknown)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Notice(
            rule: C.accent,
            title: 'Has this bike been tuned before?',
            body: 'Phase saved a copy of the settings it found. If they were changed with the FarDriver app or another tuner, say so: '
                'Phase then keeps that copy as your old tune and can replace it with one of its own.',
            actions: [
              Btn('Yes, with another app', dense: true, onPressed: () async {
                await app.setOrigin(Origin.otherApp);
                if (context.mounted) await TakeoverPage.open(context);
              }),
              Btn('No, it is stock', dense: true, onPressed: () => app.setOrigin(Origin.factory)),
            ],
          ),
        )
      else if (app.runningOldTune)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Notice(
            rule: C.accent,
            title: 'Running the tune from the other app',
            body: 'It is backed up on this phone. Phase can write one of its own tunes over it.',
            actions: [Btn.primary('Replace the old tune', dense: true, onPressed: () => TakeoverPage.open(context))],
          ),
        ),
      if (!b.unlocked)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Notice(
            title: 'Tuning is locked',
            body: 'You can read everything and watch live data now. Before the first change, Phase runs a few checks on this controller.',
            actions: [Btn('Unlock tuning', dense: true, onPressed: () => SetupPage.open(context))],
          ),
        ),
    ]);
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.unit, {this.small = false});
  final String label;
  final String value;
  final String unit;
  final bool small;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(), style: T.label),
          const SizedBox(height: 7),
          if (small)
            SizedBox(height: 28, child: Align(alignment: Alignment.centerLeft, child: Text(value, style: T.strong, maxLines: 1, overflow: TextOverflow.ellipsis)))
          else
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Text(value, style: T.num(28)),
              const SizedBox(width: 4),
              Text(unit, style: T.small),
            ]),
        ]),
      );
}

class _BikeRow extends StatelessWidget {
  const _BikeRow({required this.bike, required this.last});
  final Bike bike;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: app.connecting ? null : () => app.connect(bike),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 13, 6, 13),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(bike.name, style: T.strong.copyWith(fontSize: 16), maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (bike.demo) const Padding(padding: EdgeInsets.only(left: 8), child: Tag('Simulated')),
                if (bike.trialBaseline != null && !bike.demo) const Padding(padding: EdgeInsets.only(left: 8), child: Tag('Trial', color: C.accent)),
              ]),
              const SizedBox(height: 3),
              Text(
                bike.demo ? 'No hardware needed' : '${bike.advertisedName}  ·  ${fmtAgo(bike.lastSeen, clock.now())}',
                style: T.small,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
          Text('Connect', style: T.small.copyWith(color: C.text, fontWeight: FontWeight.w600)),
          _BikeMenu(bike: bike),
        ]),
      ),
    );
  }
}

class _BikeMenu extends StatelessWidget {
  const _BikeMenu({required this.bike});
  final Bike bike;

  @override
  Widget build(BuildContext context) => IconButton(
        icon: const Icon(Icons.more_vert, size: 20, color: C.dim),
        tooltip: 'Bike options',
        onPressed: () async {
          final app = AppScope.read(context);
          final pick = await showSheet<String>(
            context,
            (context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(bike.name, style: T.heading),
              const SizedBox(height: 14),
              Btn('Rename', onPressed: () => Navigator.pop(context, 'rename')),
              const SizedBox(height: 8),
              Btn.danger('Remove from garage', onPressed: () => Navigator.pop(context, 'delete')),
            ]),
          );
          if (!context.mounted) return;
          if (pick == 'rename') {
            final name = await askText(context, title: 'Rename bike', initial: bike.name);
            if (name != null && name.isNotEmpty) await app.renameBike(bike, name);
          } else if (pick == 'delete') {
            final ok = await confirm(context,
                title: 'Remove ${bike.name}?',
                body: 'Its backups, including the copy taken at the first read, are deleted from this phone. Nothing on the bike changes.',
                yes: 'Remove',
                danger: true);
            if (ok) await app.deleteBike(bike);
          }
        },
      );
}

/// Scan for a dongle, name the bike, connect.
class AddBikePage extends StatefulWidget {
  const AddBikePage({super.key});

  @override
  State<AddBikePage> createState() => _AddBikePageState();
}

class _AddBikePageState extends State<AddBikePage> {
  final Map<String, ScanHit> _hits = {};
  StreamSubscription<ScanHit>? _scan;
  String? _problem;
  bool _showAll = false;
  ScanHit? _picked;
  BikeKind? _kind;
  Origin? _origin;
  final _name = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    final app = AppScope.read(context);
    setState(() {
      _problem = null;
      _hits.clear();
    });
    final problem = await app.radio.prepare();
    if (!mounted) return;
    if (problem != null) return setState(() => _problem = problem);
    _scan = app.radio.scan().listen((h) {
      if (!mounted) return;
      setState(() => _hits[h.id] = h);
    }, onError: (Object e) {
      if (mounted) setState(() => _problem = 'Scanning could not start. Check that Bluetooth is on.');
    });
  }

  @override
  void dispose() {
    _scan?.cancel();
    _name.dispose();
    super.dispose();
  }

  void _pick(ScanHit h) {
    // Different bikes use the same controller, so its name cannot say which
    // one this is. The rider does.
    setState(() {
      _picked = h;
      _kind = null;
      _name.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final picked = _picked;
    if (picked != null) {
      return SubPage(
        title: 'Add a bike',
        bottom: Btn.primary(_kind == null ? 'Choose your bike to connect' : 'Connect', expand: true, onPressed: _kind == null ? null : () {
          final name = _name.text.trim().isEmpty ? _kind!.label : _name.text.trim();
          _scan?.cancel();
          AppScope.read(context).connectNew(picked, name, _kind!, origin: _origin ?? Origin.unknown);
          Navigator.of(context).pop();
        }),
        children: [
          const SectionLabel('Found', top: 16),
          Panel(child: Row(children: [
            Expanded(child: Text(picked.name, style: T.mono.copyWith(fontSize: 14))),
            Btn.quiet('Change', dense: true, onPressed: () => setState(() => _picked = null)),
          ])),
          const SectionLabel('Which bike is it?'),
          for (final k in BikeKind.choices)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                border: _kind == k ? C.accent : C.line,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                onTap: () => setState(() {
                  final wasDefault = _name.text.trim().isEmpty || BikeKind.values.any((x) => x.label == _name.text.trim()) || _name.text.trim() == 'My bike';
                  _kind = k;
                  if (wasDefault) _name.text = k == BikeKind.other ? 'My bike' : k.label;
                }),
                child: Row(children: [
                  Expanded(child: Text(k.label, style: T.strong)),
                  Text(k.volts == null ? 'Any with a FarDriver' : '${k.volts} V', style: T.small),
                ]),
              ),
            ),
          Text(
            'Not listed? Choose Other bike. Phase works with any current FarDriver controller, including one fitted as an upgrade. '
            'It cannot talk to other makes of controller.',
            style: T.small,
          ),
          const SectionLabel('Name'),
          TextField(controller: _name, style: T.body, textCapitalization: TextCapitalization.words),
          const SectionLabel('Has it been tuned before?'),
          for (final (o, title, sub) in const [
            (Origin.factory, 'No, it is stock', 'As it came'),
            (Origin.otherApp, 'Yes, with another app', 'FarDriver app or similar'),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                border: _origin == o ? C.accent : C.line,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                onTap: () => setState(() => _origin = o),
                child: Row(children: [
                  Expanded(child: Text(title, style: T.strong)),
                  Text(sub, style: T.small),
                ]),
              ),
            ),
          const SizedBox(height: 8),
          Text(
              'Phase reads the controller first and saves a copy of its settings, whichever they are. Nothing is written to the bike at this step. '
              'Close the FarDriver app completely first: the dongle talks to one app at a time.',
              style: T.small),
        ],
      );
    }

    final all = _hits.values.toList()..sort((a, b) => b.rssi.compareTo(a.rssi));
    final known = all.where((h) => h.recognised).toList();
    final rest = all.where((h) => !h.recognised).toList();
    return SubPage(
      title: 'Add a bike',
      children: [
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Notice(kind: NoticeKind.danger, title: 'Bluetooth is not ready', body: _problem, actions: [Btn('Try again', dense: true, onPressed: _start)]),
          )
        else ...[
          SectionLabel('Controllers nearby',
              top: 16, trailing: const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: C.dim))),
          if (known.isEmpty)
            const Panel(
              child: Text(
                'Nothing yet. Switch the bike on. If it uses a plug-in dongle, check that is in the controller\'s 4-pin port. '
                'Close the official app if it is open: only one phone can be connected at a time.',
                style: T.bodyDim,
              ),
            )
          else
            Panel(
              padding: EdgeInsets.zero,
              child: Column(children: [for (var i = 0; i < known.length; i++) _HitRow(hit: known[i], last: i == known.length - 1, onTap: () => _pick(known[i]))]),
            ),
          if (rest.isNotEmpty) ...[
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: Btn.quiet(_showAll ? 'Hide other devices' : 'Show ${rest.length} other device${rest.length == 1 ? '' : 's'}',
                  dense: true, onPressed: () => setState(() => _showAll = !_showAll)),
            ),
            if (_showAll)
              Panel(
                padding: EdgeInsets.zero,
                child: Column(children: [for (var i = 0; i < rest.length; i++) _HitRow(hit: rest[i], last: i == rest.length - 1, onTap: () => _pick(rest[i]))]),
              ),
          ],
        ],
      ],
    );
  }
}

class _HitRow extends StatelessWidget {
  const _HitRow({required this.hit, required this.last, required this.onTap});
  final ScanHit hit;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bars = hit.rssi > -60 ? 3 : (hit.rssi > -75 ? 2 : 1);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
        child: Row(children: [
          Expanded(child: Text(hit.name, style: T.mono.copyWith(fontSize: 14), maxLines: 1, overflow: TextOverflow.ellipsis)),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < 3; i++)
              Container(width: 3, height: 5.0 + i * 4, margin: const EdgeInsets.only(left: 2), color: i < bars ? C.dim : C.line),
          ]),
          const SizedBox(width: 12),
          const Icon(Icons.chevron_right, size: 20, color: C.faint),
        ]),
      ),
    );
  }
}
