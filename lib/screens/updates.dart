import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/updates.dart';
import '../core/version.dart';
import '../theme.dart';
import '../widgets.dart';

/// Shown in the garage once an update has been found.
class UpdateNotice extends StatelessWidget {
  const UpdateNotice({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final u = app.updates, i = u.info;
    // While it is still downloading by itself there is nothing to do yet.
    if (i == null || u.stage == UpdateStage.downloading || u.stage == UpdateStage.checking) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Notice(
        rule: C.accent,
        title: 'Phase ${i.version} is ${u.stage == UpdateStage.available ? 'out' : 'ready'}',
        body: u.problem ?? (i.notes.isEmpty ? 'Your bikes, backups and tunes stay as they are.' : i.notes.first),
        actions: [
          u.stage == UpdateStage.available
              ? Btn.primary('Download', dense: true, onPressed: u.download)
              : Btn.primary('Update', dense: true, busy: u.stage == UpdateStage.installing, onPressed: u.install),
          Btn.quiet('Details', dense: true, onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UpdatesPage()))),
        ],
      ),
    );
  }
}

class UpdatesPage extends StatelessWidget {
  const UpdatesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final u = app.updates, i = u.info;
    final feed = u.address();
    final busy = u.busy();

    return SubPage(title: 'Updates', children: [
      const SizedBox(height: 16),
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            switch (u.stage) {
              UpdateStage.idle => 'Phase $appVersion',
              UpdateStage.checking => 'Looking for updates',
              UpdateStage.current => 'Phase is up to date',
              UpdateStage.available || UpdateStage.downloading || UpdateStage.ready || UpdateStage.installing => 'Phase ${i!.version}',
            },
            style: T.heading,
          ),
          const SizedBox(height: 4),
          Text(
            switch (u.stage) {
              UpdateStage.available => '${fmtBytes(i!.size)} to download. You have $appVersion.',
              UpdateStage.downloading => 'Downloading, ${(u.progress * 100).round()}% of ${fmtBytes(i!.size)}.',
              UpdateStage.ready || UpdateStage.installing => 'Downloaded and checked. You have $appVersion.',
              _ => 'Installed version: $appVersion.',
            },
            style: T.bodyDim,
          ),
          if (u.stage == UpdateStage.downloading) ...[
            const SizedBox(height: 12),
            ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: u.progress, minHeight: 3)),
          ],
          if (i != null && i.notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final n in i.notes) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('· $n', style: T.small.copyWith(color: C.text))),
          ],
          if (u.problem != null) ...[
            const SizedBox(height: 10),
            Text(u.problem!, style: T.small.copyWith(color: C.warn)),
          ],
          if (feed != null) ...[
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: switch (u.stage) {
                UpdateStage.available || UpdateStage.downloading =>
                  Btn.primary('Download', dense: true, busy: u.stage == UpdateStage.downloading, onPressed: u.download),
                UpdateStage.ready || UpdateStage.installing =>
                  Btn.primary('Update', dense: true, busy: u.stage == UpdateStage.installing, onPressed: busy == null ? u.install : null),
                _ => Btn('Check now', dense: true, busy: u.stage == UpdateStage.checking, onPressed: u.check),
              },
            ),
          ],
          if (u.stage == UpdateStage.ready) ...[
            const SizedBox(height: 10),
            Text(
              busy ?? 'Phase closes while Android replaces it. Open it again afterwards. Your bikes, backups and tunes stay as they are.',
              style: T.small,
            ),
          ],
        ]),
      ),
      const SizedBox(height: 8),
      Panel(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Update automatically', style: T.strong),
              const SizedBox(height: 3),
              Text('Looks when Phase opens and downloads what it finds. Installing still waits for you.', style: T.small),
            ]),
          ),
          Switch(value: app.settings.autoUpdate, onChanged: app.setAutoUpdate),
        ]),
      ),
      const SectionLabel('Where updates come from'),
      if (feed == null)
        const Notice(
          title: 'No update address yet',
          body: 'Enter the address updates are published at: a GitHub project such as name/phase, or a computer on your Wi-Fi such as 192.168.1.20:8080.',
        )
      else
        Panel(child: Text(app.settings.updateFeed.isEmpty ? feed.toString() : app.settings.updateFeed, style: T.mono.copyWith(fontSize: 13))),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: Btn(feed == null ? 'Set address' : 'Change address', dense: true, onPressed: u.working ? null : () => _address(context, app)),
      ),
      const SizedBox(height: 14),
      Text(
        'Every download is checked against the published size and SHA-256. Android then only accepts it if it carries the same signature as the Phase already on this phone.',
        style: T.small.copyWith(color: C.faint),
      ),
    ]);
  }

  Future<void> _address(BuildContext context, AppState app) async {
    final t = await askText(context, title: 'Update address', initial: app.settings.updateFeed, hint: 'name/phase or 192.168.1.20:8080');
    if (t == null || !context.mounted) return;
    if (!app.setUpdateFeed(t)) {
      toast(context, 'That is not an address Phase can use.');
    } else if (app.updates.address() != null) {
      app.updates.check();
    }
  }
}

String updateLine(AppState app) {
  final u = app.updates;
  return switch (u.stage) {
    UpdateStage.ready || UpdateStage.installing => 'Phase ${u.info!.version} is ready to install',
    UpdateStage.available => 'Phase ${u.info!.version} is out',
    UpdateStage.downloading => 'Downloading Phase ${u.info!.version}',
    _ => u.address() == null ? 'Version $appVersion, no update address set' : 'Version $appVersion',
  };
}
