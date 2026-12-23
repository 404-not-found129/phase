import 'dart:convert';

import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/version.dart';
import '../theme.dart';
import '../widgets.dart';
import 'updates.dart';
import 'bike_settings.dart';
import 'firmware.dart';
import 'setup.dart';
import 'shell.dart';

void _push(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

class ServiceScreen extends StatelessWidget {
  const ServiceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final b = app.bike, id = app.identity, img = app.current;
    final saved = img == null ? null : Identity.savedAt(img);
    final backups = b == null ? app.snapshots.length : app.snapshotsFor(b).length;

    return TabBody(children: [
      const TabHeader('Service'),
      if (app.connected && id != null && img != null) ...[
        const SectionLabel('Controller', top: 4),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(children: [
            KV('Model name', b?.advertisedName ?? '', mono: true),
            KV('Firmware', id.firmwareKey, mono: true),
            KV('Serial number', id.serial, mono: true),
            KV('Built for', '${fmtNum(id.hwVolts, 0)} V,  ${fmtNum(id.hwLineAmps, 0)} A battery,  ${fmtNum(id.hwPhaseAmps, 0)} A motor'),
            KV('Times saved', '${img.rawOf('save_count') ?? 0}'),
            KV('Last saved', saved == null ? 'Unknown' : fmtDate(saved), last: true),
          ]),
        ),
      ],
      SectionLabel(b == null ? 'Bike' : b.name, top: app.connected ? 28 : 4),
      Panel(
        padding: EdgeInsets.zero,
        child: Column(children: [
          _Nav('Bike settings', 'Battery limits and the speed readout', enabled: b != null, onTap: () => BikeSettingsPage.open(context)),
          _Nav('Backups', backups == 0 ? 'None yet' : '$backups on this phone, ${app.tunedElsewhere ? 'old tune' : 'stock tune'} included', onTap: () => _push(context, const BackupsPage())),
          _Nav(
            'Tuning checks',
            b == null ? 'Connect a bike first' : (b.unlocked ? 'Passed for firmware ${b.firmwareKey}' : 'Not run yet, tuning is locked'),
            enabled: app.connected,
            last: true,
            onTap: () => SetupPage.open(context),
          ),
        ]),
      ),
      const SectionLabel('Records'),
      Panel(
        padding: EdgeInsets.zero,
        child: Column(children: [
          _Nav('Faults', app.faultLog.isEmpty ? 'None recorded' : '${app.faultLog.length} recorded', onTap: () => _push(context, const FaultsPage())),
          _Nav('Ride logs', 'Recordings made on the Live tab', last: true, onTap: () => RideLogsPage.open(context)),
        ]),
      ),
      const SectionLabel('Tools'),
      Panel(
        padding: EdgeInsets.zero,
        child: Column(children: [
          _Nav('Firmware', id == null ? 'Inspect a firmware file' : 'Installed: ${id.firmwareKey}', onTap: () => _push(context, const FirmwarePage())),
          _Nav('Raw memory', 'Every word the controller reports', enabled: app.connected, last: true, onTap: () => _push(context, const RegistersPage())),
        ]),
      ),
      const SectionLabel('App'),
      Panel(
        padding: EdgeInsets.zero,
        child: Column(children: [
          _Nav('Updates', updateLine(app), onTap: () => _push(context, const UpdatesPage())),
          _Nav('Safety and about', 'What Phase does, what it will not do, credits', last: true, onTap: () => _push(context, const AboutPage())),
        ]),
      ),
    ]);
  }
}

class _Nav extends StatelessWidget {
  const _Nav(this.title, this.sub, {required this.onTap, this.last = false, this.enabled = true});
  final String title;
  final String sub;
  final VoidCallback onTap;
  final bool last;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: enabled ? 1 : 0.45,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 13, 10, 13),
            decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: T.strong.copyWith(fontSize: 16)),
                  const SizedBox(height: 2),
                  Text(sub, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
              const Icon(Icons.chevron_right, size: 20, color: C.faint),
            ]),
          ),
        ),
      );
}

// ---- backups --------------------------------------------------------------

class BackupsPage extends StatelessWidget {
  const BackupsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final b = app.bike;
    final list = b == null ? app.snapshots : app.snapshotsFor(b);
    String owner(Snapshot s) => app.bikes.where((x) => x.id == s.bikeId).firstOrNull?.name ?? 'Removed bike';

    return SubPage(
      title: 'Backups',
      children: [
        const SizedBox(height: 14),
        Text(
          'A backup is a full copy of the controller\'s settings. One is taken the first time a bike connects and again before every change.',
          style: T.bodyDim,
        ),
        const SizedBox(height: 14),
        Btn('Back up now', icon: Icons.add, onPressed: app.connected
            ? () async {
                final name = await askText(context, title: 'Name this backup', hint: 'Before the trail day');
                if (name == null) return;
                await app.backupNow(name.isEmpty ? 'Manual backup' : name);
              }
            : null),
        SectionLabel(b == null ? 'All bikes' : b.name),
        if (list.isEmpty)
          const Panel(child: Text('No backups yet.', style: T.bodyDim))
        else
          Panel(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < list.length; i++)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _push(context, SnapshotPage(snapshot: list[i])),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
                    decoration: BoxDecoration(border: i == list.length - 1 ? null : const Border(bottom: BorderSide(color: C.line))),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(list[i].label, style: T.strong, maxLines: 1, overflow: TextOverflow.ellipsis),
                          const SizedBox(height: 2),
                          Text('${fmtDate(list[i].time)}${b == null ? '  ·  ${owner(list[i])}' : ''}', style: T.small),
                        ]),
                      ),
                      if (app.snapshotTag(list[i]) case final tag?) Tag(tag, color: list[i].kind == SnapshotKind.manual ? C.dim : C.ok),
                      const Icon(Icons.chevron_right, size: 20, color: C.faint),
                    ]),
                  ),
                ),
            ]),
          ),
      ],
    );
  }
}

class SnapshotPage extends StatelessWidget {
  const SnapshotPage({super.key, required this.snapshot});
  final Snapshot snapshot;

  static const _shown = ['line_current', 'phase_current', 'low_speed', 'mid_speed', 'high_speed', 'throttle_accel', 'throttle_profile', 'regen_mode'];

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = snapshot;
    if (!app.snapshots.contains(s)) return const SubPage(title: 'Backup', children: [Empty(title: 'Deleted', body: 'This backup is no longer saved.')]);
    final mine = app.connected && app.bike?.id == s.bikeId;
    final diffs = mine ? app.current!.diff(s.image, where: (f) => f.editable) : const <FieldDiff>[];
    final other = mine ? app.current!.diff(s.image, where: (f) => !f.editable && !f.volatile && f.kind == FieldKind.setting) : const <FieldDiff>[];
    final stamp = '${s.time.year}${s.time.month.toString().padLeft(2, '0')}${s.time.day.toString().padLeft(2, '0')}';
    final base = '${app.snapshotFileStem(s)}-$stamp';
    final heb = s.image.toHeb();

    return SubPage(
      title: 'Backup',
      bottom: mine && app.canWrite
          ? Btn.primary(diffs.isEmpty ? 'The bike already matches' : 'Load into Tune', expand: true, onPressed: diffs.isEmpty
              ? null
              : () {
                  app.loadSnapshot(s);
                  Tabs.open(context, Tabs.tune);
                })
          : null,
      children: [
        const SizedBox(height: 18),
        Row(children: [
          Expanded(child: Text(s.label, style: T.title)),
          if (s.kind != SnapshotKind.manual)
            if (app.snapshotTag(s) case final tag?) Tag(tag, color: C.ok),
        ]),
        const SizedBox(height: 6),
        Text('Taken ${fmtDate(s.time)}', style: T.small),
        const SectionLabel('Main settings'),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(children: [
            for (var i = 0; i < _shown.length; i++)
              KV(field(_shown[i]).name, field(_shown[i]).format(s.image[field(_shown[i]).addr] ?? 0), mono: true, last: i == _shown.length - 1),
          ]),
        ),
        if (mine) ...[
          SectionLabel(diffs.isEmpty ? 'Compared with the bike' : '${diffs.length} setting${diffs.length == 1 ? '' : 's'} differ from the bike'),
          if (diffs.isEmpty)
            const Text('Everything Phase can change matches this backup.', style: T.bodyDim)
          else
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(children: [
                for (var i = 0; i < diffs.length; i++)
                  KV(diffs[i].field.name, '${diffs[i].field.formatRaw(diffs[i].from)}  →  ${diffs[i].field.formatRaw(diffs[i].to)}',
                      mono: true, last: i == diffs.length - 1),
              ]),
            ),
          if (other.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Notice(
                kind: NoticeKind.warn,
                body: '${other.length} setting${other.length == 1 ? '' : 's'} that Phase keeps read-only also differ. '
                    'To put those back, export the .heb file below and load it with the official FarDriver app.',
              ),
            ),
        ],
        const SectionLabel('Export'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (heb != null) Btn('Share .heb', dense: true, onPressed: () => app.services.share('$base.heb', heb)),
          if (heb != null)
            Btn('Save .heb to phone', dense: true, onPressed: () async {
              final ok = await app.services.saveAs('$base.heb', heb);
              if (ok && context.mounted) toast(context, 'Saved $base.heb');
            }),
          Btn('Share full copy', dense: true, onPressed: () => app.services.share('$base.phase-backup.json', utf8.encode(jsonEncode(s.toJson())), mime: 'application/json')),
        ]),
        if (heb == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('This backup was taken before the controller had sent its second settings section, so it cannot be written as a .heb file.',
                style: T.small.copyWith(color: C.warn)),
          ),
        const SizedBox(height: 8),
        Text(
          'A .heb file is the format the official FarDriver app saves and loads, so a backup can be restored with it even without Phase.',
          style: T.small.copyWith(color: C.faint),
        ),
        if (s.kind != SnapshotKind.stock) ...[
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerLeft,
            child: Btn.danger('Delete this backup', dense: true, onPressed: () async {
              final ok = await confirm(context, title: 'Delete this backup?', body: 'It is removed from this phone. Nothing on the bike changes.', yes: 'Delete', danger: true);
              if (!ok) return;
              await app.deleteSnapshot(s);
              if (context.mounted) Navigator.of(context).pop();
            }),
          ),
        ],
      ],
    );
  }
}

// ---- faults ---------------------------------------------------------------

class FaultsPage extends StatelessWidget {
  const FaultsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return SubPage(
      title: 'Faults',
      children: [
        const SectionLabel('Right now', top: 16),
        if (!app.connected)
          const Text('Not connected.', style: T.bodyDim)
        else
          ValueListenableBuilder<Telemetry?>(
            valueListenable: app.live,
            builder: (context, t, _) {
              final faults = t?.faults ?? const <Fault>[];
              if (faults.isEmpty) return const Notice(kind: NoticeKind.ok, body: 'The controller is reporting no faults.');
              return Column(children: [
                for (final f in faults)
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: Notice(kind: NoticeKind.danger, title: 'Fault ${f.code}: ${f.title}', body: f.advice)),
              ]);
            },
          ),
        SectionLabel('Seen while connected', trailing: app.faultLog.isEmpty
            ? null
            : GestureDetector(
                onTap: () async {
                  final ok = await confirm(context, title: 'Clear the fault history?', body: 'Only the list on this phone is cleared.', yes: 'Clear');
                  if (!ok) return;
                  await app.clearFaultLog();
                },
                child: Text('CLEAR', style: T.label.copyWith(color: C.dim)),
              )),
        if (app.faultLog.isEmpty)
          const Text('Nothing recorded. Faults that appear while the app is connected are listed here.', style: T.bodyDim)
        else
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(children: [
              for (var i = 0; i < app.faultLog.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(border: i == app.faultLog.length - 1 ? null : const Border(bottom: BorderSide(color: C.line))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(faultsIn(app.faultLog[i].bits).map((f) => f.title).join(', '), style: T.strong),
                    const SizedBox(height: 2),
                    Text(
                      '${fmtDate(app.faultLog[i].time)}  ·  ${app.bikes.where((b) => b.id == app.faultLog[i].bikeId).firstOrNull?.name ?? 'Removed bike'}',
                      style: T.small,
                    ),
                  ]),
                ),
            ]),
          ),
        const SectionLabel('All fault codes'),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(children: [
            for (var i = 0; i < faultTable.length; i++)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(border: i == faultTable.length - 1 ? null : const Border(bottom: BorderSide(color: C.line))),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 62, child: Text(faultTable[i].code, style: T.mono.copyWith(color: C.dim))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(faultTable[i].title, style: T.body),
                      const SizedBox(height: 2),
                      Text(faultTable[i].advice, style: T.small),
                    ]),
                  ),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Text('The number is how many times the bike\'s fault light blinks.', style: T.small.copyWith(color: C.faint)),
      ],
    );
  }
}

// ---- ride logs ------------------------------------------------------------

class RideLogsPage extends StatefulWidget {
  const RideLogsPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RideLogsPage()));

  @override
  State<RideLogsPage> createState() => _RideLogsPageState();
}

class _RideLogsPageState extends State<RideLogsPage> {
  List<RideLogInfo>? _logs;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  Future<void> _load() async {
    final l = await AppScope.read(context).listLogs();
    if (mounted) setState(() => _logs = l);
  }

  String _when(String name) {
    final m = RegExp(r'ride-(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})').firstMatch(name);
    if (m == null) return name;
    return fmtDate(DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!)));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final logs = _logs;
    return SubPage(
      title: 'Ride logs',
      children: [
        const SizedBox(height: 14),
        Text('Recordings from the Live tab. Each is a CSV file that opens in any spreadsheet.', style: T.bodyDim),
        const SizedBox(height: 16),
        if (logs == null)
          const SizedBox.shrink()
        else if (logs.isEmpty)
          const Panel(child: Text('No recordings yet. Press Record on the Live tab while connected.', style: T.bodyDim))
        else
          Panel(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < logs.length; i++)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                  decoration: BoxDecoration(border: i == logs.length - 1 ? null : const Border(bottom: BorderSide(color: C.line))),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_when(logs[i].name), style: T.strong),
                        const SizedBox(height: 2),
                        Text('${fmtBytes(logs[i].bytes)}${app.logName == logs[i].name ? '  ·  recording now' : ''}', style: T.small),
                      ]),
                    ),
                    Btn.quiet('Share', dense: true, onPressed: () async {
                      final text = await app.store.read('logs/${logs[i].name}');
                      if (text != null) await app.services.share(logs[i].name, utf8.encode(text), mime: 'text/csv');
                    }),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, size: 20, color: C.dim),
                      tooltip: 'Delete',
                      onPressed: app.logName == logs[i].name
                          ? null
                          : () async {
                              final ok = await confirm(context, title: 'Delete this recording?', body: _when(logs[i].name), yes: 'Delete', danger: true);
                              if (!ok) return;
                              await app.store.delete('logs/${logs[i].name}');
                              await _load();
                            },
                    ),
                  ]),
                ),
            ]),
          ),
      ],
    );
  }
}

// ---- raw memory -----------------------------------------------------------

class RegistersPage extends StatelessWidget {
  const RegistersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!app.connected) return const SubPage(title: 'Raw memory', children: [Empty(title: 'Not connected', body: 'Connect to the bike first.')]);
    return Ticker(
      builder: (context) {
        final mem = app.session?.memory;
        final img = mem?.image();
        if (img == null) return const SubPage(title: 'Raw memory', children: []);
        final addrs = img.words.keys.toList()..sort();
        String hx(int v, int w) => v.toRadixString(16).toUpperCase().padLeft(w, '0');
        return SubPage(
          title: 'Raw memory',
          children: [
            const SizedBox(height: 14),
            Text('Read-only. Each row is one 16-bit word as the controller reports it, updated live.', style: T.bodyDim),
            const SizedBox(height: 14),
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Column(children: [
                for (final a in addrs)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    decoration: BoxDecoration(border: a == addrs.last ? null : const Border(bottom: BorderSide(color: C.line))),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 34, child: Text(hx(a, 2), style: T.mono.copyWith(color: C.faint))),
                      SizedBox(width: 48, child: Text(hx(img[a]!, 4), style: T.mono)),
                      SizedBox(width: 54, child: Text('${img[a]!}', style: T.mono.copyWith(color: C.dim), textAlign: TextAlign.right)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          (fieldsByAddr[a] ?? const <Field>[]).map((f) => f.name).join(' / '),
                          style: T.small.copyWith(fontSize: 12.5),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ]),
                  ),
              ]),
            ),
            if (img.second != null) ...[
              const SectionLabel('Second settings section'),
              Panel(
                padding: const EdgeInsets.all(12),
                child: Text(
                  [
                    for (var i = 0; i < img.second!.length; i += 6)
                      '${hx(i, 2)}  ${img.second!.sublist(i, i + 6).map((w) => hx(w, 4)).join(' ')}',
                  ].join('\n'),
                  style: T.mono.copyWith(fontSize: 12, height: 1.5, color: C.dim),
                ),
              ),
              const SizedBox(height: 8),
              Text('Nobody has published what these 192 words mean. Phase only backs them up.', style: T.small.copyWith(color: C.faint)),
            ],
          ],
        );
      },
    );
  }
}

// ---- about ----------------------------------------------------------------

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) => SubPage(
        title: 'Safety and about',
        children: [
          const SectionLabel('How Phase keeps a tune safe', top: 16),
          const _Point('First read first', 'The first read of a controller is saved before anything changes: its stock tune, or the old tune if another app got there first. Every limit is worked out from that copy, not from a table of other people\'s bikes.'),
          const _Point('Try before you save', 'Changes go to working memory. The bike runs them, but switching it off brings back what was saved. Save is a separate, deliberate step.'),
          const _Point('Written, then proven', 'Each value is read back twice after writing. A mismatch or a new fault undoes the whole change.'),
          const _Point('Only what is understood', 'Phase edits the settings whose meaning has been confirmed on real hardware. Protection limits, motor data and wiring options are shown but stay read-only.'),
          const _Point('Never on the move', 'Nothing is written while the wheel is turning or a fault is showing.'),
          const SectionLabel('What it will not do'),
          const _Point('Raise current past your battery', 'Without the pack\'s rating entered, current limits stop at stock.'),
          const _Point('Install firmware on a real controller', 'The update handshake has not been confirmed on hardware, and getting it wrong can leave a controller that will not start. Files can be inspected, and the full process can be run on the demo bike.'),
          const _Point('Motor self-learning or factory reset', 'Use the official app for those.'),
          const SectionLabel('On the bike'),
          const Notice(
            kind: NoticeKind.warn,
            body: 'Tune with the bike on a stand or held still. Unplug the dongle before riding: switch off, unplug, switch on. '
                'After saving a tune, switch off and on once and check it is still there.',
          ),
          const SizedBox(height: 10),
          const Notice(
            body: 'More power means more heat and more wear, and can make a small bike a handful for a new rider. Local rules on speed and power for off-road and road use are yours to check.',
          ),
          const SectionLabel('Credits'),
          Text(
            'The controller protocol was worked out by the community. Phase builds on the published notes of the fardriver-controllers project by Jack Humbert '
            'and the trailtune project by Aaron Storrer (Utah E-Moto Guide), both under the MIT licence, with further facts from other public write-ups. '
            'Type is set in Barlow and IBM Plex Mono, under the SIL Open Font Licence.',
            style: T.bodyDim,
          ),
          const SizedBox(height: 10),
          Text('Phase is independent. It is not made or endorsed by FarDriver or by any bike maker.', style: T.bodyDim),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: Btn('Open-source licences', dense: true, onPressed: () => showLicensePage(context: context, applicationName: 'Phase', applicationVersion: appVersion)),
          ),
          const SizedBox(height: 16),
          Text('Version $appVersion', style: T.small.copyWith(color: C.faint)),
        ],
      );
}

class _Point extends StatelessWidget {
  const _Point(this.title, this.body);
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: T.strong),
          const SizedBox(height: 3),
          Text(body, style: T.bodyDim),
        ]),
      );
}
