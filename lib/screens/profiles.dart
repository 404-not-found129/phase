import 'dart:convert';

import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'shell.dart';

class ProfilesScreen extends StatelessWidget {
  const ProfilesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return TabBody(children: [
      const TabHeader('Profiles'),
      Text('A profile is a tune saved on this phone. Load one onto any bike, or send the file to someone else.', style: T.bodyDim),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(
          child: Btn.primary(
            app.draft.isEmpty ? 'Save the bike\'s tune' : 'Save the edited tune',
            onPressed: app.connected ? () => _save(context, app) : null,
          ),
        ),
        const SizedBox(width: 8),
        Btn('Import', onPressed: () => _import(context, app)),
      ]),
      if (!app.connected)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('Connect a bike to save its tune as a profile.', style: T.small.copyWith(color: C.faint))),
      SectionLabel('Saved  ·  ${app.profiles.length}'),
      if (app.profiles.isEmpty)
        const Panel(child: Text('Nothing saved yet. The ready-made tunes live on the Tune tab.', style: T.bodyDim))
      else
        Panel(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (var i = 0; i < app.profiles.length; i++) _ProfileRow(profile: app.profiles[i], last: i == app.profiles.length - 1),
          ]),
        ),
    ]);
  }

  static Future<void> _save(BuildContext context, AppState app) async {
    final name = await askText(context, title: 'Name this profile', hint: 'Back field, wet', initial: app.draftLabel ?? '');
    if (name == null || name.isEmpty) return;
    await app.saveProfile(name);
    if (context.mounted) toast(context, 'Saved "$name".');
  }

  static Future<void> _import(BuildContext context, AppState app) async {
    final picked = await app.services.pickFile();
    if (picked == null) return;
    try {
      final p = await app.importProfile(picked.$2);
      if (context.mounted) toast(context, 'Imported "${p.name}".');
    } on FormatException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }
}

String _summary(Profile p) {
  String v(String id, String unit) => p.values[id] == null ? '' : '${p.values[id]!.round()} $unit';
  return [v('line_current', 'A battery'), v('phase_current', 'A motor'), v('high_speed', 'RPM')].where((s) => s.isNotEmpty).join('  ·  ');
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.profile, required this.last});
  final Profile profile;
  final bool last;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProfilePage(profile: profile))),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 13, 10, 13),
          decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(profile.name, style: T.strong.copyWith(fontSize: 16), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Text(_summary(profile), style: T.small.copyWith(color: C.dim), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            const Icon(Icons.chevron_right, size: 20, color: C.faint),
          ]),
        ),
      );
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, required this.profile});
  final Profile profile;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = profile;
    if (!app.profiles.contains(p)) {
      return const SubPage(title: 'Profile', children: [Empty(title: 'Deleted', body: 'This profile is no longer saved.')]);
    }
    final img = app.current;
    final canCompare = app.connected && img != null && app.policy != null;
    final resolved = canCompare ? app.resolveProfile(p) : null;
    final set = resolved == null ? null : ChangeSet.fromDraft(img!, resolved.draft);
    final sameKind = app.bike != null && p.sourceFirmware == app.bike!.firmwareKey && (p.sourceVolts == null || p.sourceVolts == app.identity?.hwVolts);
    final bytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(p.toJson()));
    final file = '${p.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim().replaceAll(' ', '-')}.phase.json';

    return SubPage(
      title: 'Profile',
      bottom: canCompare
          ? Btn.primary(
              set!.isEmpty ? 'The bike already matches' : 'Load into Tune',
              expand: true,
              onPressed: set.isEmpty
                  ? null
                  : () {
                      app.loadProfile(p);
                      Tabs.open(context, Tabs.tune);
                    },
            )
          : null,
      children: [
        const SizedBox(height: 18),
        Text(p.name, style: T.title),
        const SizedBox(height: 6),
        Text(
          'Saved ${fmtDate(p.created)}${p.sourceModel.isEmpty ? '' : '\nMade on ${p.sourceModel}, firmware ${p.sourceFirmware}'}',
          style: T.small,
        ),
        if (canCompare && p.sourceFirmware.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: sameKind
                ? const Notice(kind: NoticeKind.ok, body: 'Made on the same kind of controller as the one connected.')
                : const Notice(
                    kind: NoticeKind.warn,
                    title: 'Made on a different controller',
                    body: 'Each value is checked against this bike\'s own limits when you load it. Anything outside is pulled back and listed.',
                  ),
          ),
        for (final n in resolved?.notes ?? const <String>[]) Padding(padding: const EdgeInsets.only(top: 10), child: Notice(body: n)),
        if (set != null) ...[
          SectionLabel(set.isEmpty ? 'Compared with the bike' : '${set.length} setting${set.length == 1 ? '' : 's'} would change'),
          if (set.isEmpty)
            const Text('Every setting in this profile already matches the bike.', style: T.bodyDim)
          else
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(children: [
                for (var i = 0; i < set.changes.length; i++)
                  KV(set.changes[i].field.name, '${set.changes[i].field.formatRaw(set.changes[i].from)}  →  ${set.changes[i].field.formatRaw(set.changes[i].to)}',
                      mono: true, last: i == set.changes.length - 1),
              ]),
            ),
        ] else ...[
          const SectionLabel('What it holds'),
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(children: [
              for (final (i, e) in p.values.entries.where((e) => !RegExp(r'_\d+$').hasMatch(e.key)).indexed)
                KV(field(e.key).name, field(e.key).formatRaw(field(e.key).encode(e.value)), mono: true, last: i == p.values.entries.where((e) => !RegExp(r'_\d+$').hasMatch(e.key)).length - 1),
            ]),
          ),
          const SizedBox(height: 8),
          Text('Plus the power and regen curves. Connect a bike to compare and load.', style: T.small.copyWith(color: C.faint)),
        ],
        const SectionLabel('File'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          Btn('Share', dense: true, onPressed: () => app.services.share(file, bytes, mime: 'application/json')),
          Btn('Save to phone', dense: true, onPressed: () async {
            final ok = await app.services.saveAs(file, bytes);
            if (ok && context.mounted) toast(context, 'Saved $file');
          }),
          Btn('Rename', dense: true, onPressed: () async {
            final name = await askText(context, title: 'Rename profile', initial: p.name);
            if (name != null && name.isNotEmpty) await app.renameProfile(p, name);
          }),
          Btn.danger('Delete', dense: true, onPressed: () async {
            final ok = await confirm(context, title: 'Delete "${p.name}"?', body: 'The profile is removed from this phone. Nothing on any bike changes.', yes: 'Delete', danger: true);
            if (!ok) return;
            await app.deleteProfile(p);
            if (context.mounted) Navigator.of(context).pop();
          }),
        ]),
      ],
    );
  }
}
