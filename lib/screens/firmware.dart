import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../theme.dart';
import '../widgets.dart';

class FirmwarePage extends StatefulWidget {
  const FirmwarePage({super.key});

  @override
  State<FirmwarePage> createState() => _FirmwarePageState();
}

class _FirmwarePageState extends State<FirmwarePage> {
  FirmwareImage? _image;
  FlashProgress? _progress;
  FlashResult? _result;
  bool _running = false;

  Future<void> _pick(AppState app) async {
    final f = await app.services.pickFile();
    if (f == null) return;
    setState(() {
      _image = FirmwareImage.inspect(f.$1, f.$2);
      _result = null;
      _progress = null;
    });
  }

  Future<void> _install(AppState app, FirmwareImage image) async {
    final s = app.session;
    if (s == null) return;
    setState(() {
      _running = true;
      _result = null;
    });
    app.working = true;
    final r = await FirmwareFlasher(s).flash(image, onProgress: (p) {
      if (mounted) setState(() => _progress = p);
    });
    app.working = false;
    if (mounted) {
      setState(() {
        _running = false;
        _result = r;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.identity;
    final image = _image;
    final simulated = app.sim != null;
    final verified = id != null && verifiedFirmware.containsKey(id.firmwareKey);
    final compat = image == null || id == null ? null : image.compatibleWith(id);
    final blocker = image == null || app.session == null ? null : FirmwareFlasher(app.session!).blocker(image);

    return PopScope(
      canPop: !_running,
      child: SubPage(
        title: 'Firmware',
        children: [
          const SectionLabel('Installed', top: 16),
          if (id == null)
            const Text('Connect a bike to see what it is running.', style: T.bodyDim)
          else ...[
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(children: [
                KV('Version', id.firmwareKey, mono: true),
                KV('Hardware generation', id.hardware, mono: true),
                KV('Revision', '${id.revision}', mono: true),
                KV('Parameter set', '${id.parameterSet}', mono: true, last: true),
              ]),
            ),
            const SizedBox(height: 10),
            verified
                ? Notice(kind: NoticeKind.ok, title: 'Confirmed for tuning', body: verifiedFirmware[id.firmwareKey])
                : const Notice(
                    title: 'Not yet confirmed by the community',
                    body: 'Nobody has published a write test on this version. Phase runs its own checks on your controller before unlocking tuning.',
                  ),
          ],
          const SectionLabel('Check a firmware file'),
          Text(
            'Phase can read a controller firmware file and tell you whether it is intact and whether it belongs on this controller.',
            style: T.bodyDim,
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            Btn('Choose a file', dense: true, onPressed: _running ? null : () => _pick(app)),
            if (simulated)
              Btn('Use the sample file', dense: true, onPressed: _running ? null : () => setState(() {
                    _image = FirmwareImage.demo();
                    _result = null;
                    _progress = null;
                  })),
          ]),
          if (image != null) ...[
            const SizedBox(height: 14),
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(image.name, style: T.mono.copyWith(fontSize: 14)),
                const SizedBox(height: 4),
                Text('${fmtBytes(image.bytes.length)}  ·  ${image.family.label}', style: T.small),
                const SizedBox(height: 12),
                for (final c in image.checks) _Check(c.title, c.detail, c.state),
                if (compat != null)
                  _Check(
                    'Fits this controller',
                    switch (compat) {
                      Compatibility.match => 'Built for hardware generation ${id!.hardware}, which is what is connected.',
                      Compatibility.mismatch => 'Built for a different processor than the connected controller uses. Do not install it.',
                      Compatibility.unknown => 'Phase cannot tell which hardware this file is for.',
                    },
                    switch (compat) { Compatibility.match => CheckState.pass, Compatibility.mismatch => CheckState.fail, Compatibility.unknown => CheckState.warn },
                  ),
                const SizedBox(height: 4),
                Text('SHA-256', style: T.label),
                const SizedBox(height: 4),
                Text(image.sha256, style: T.mono.copyWith(fontSize: 11.5, color: C.dim)),
              ]),
            ),
          ],
          const SectionLabel('Install'),
          if (!simulated)
            const Notice(
              title: 'Switched off for real controllers',
              body: 'Two public descriptions of the update handshake disagree, and nobody is known to have run an independent updater against real hardware. '
                  'A wrong first packet can leave a controller that will not start, so this build only installs on the demo bike. '
                  'Use the official app to update a real controller.',
            )
          else if (image == null)
            Text('Choose a file above. On the demo bike the whole update runs against a simulated controller.', style: T.bodyDim)
          else if (_running || _result != null) ...[
            if (_progress != null) ...[
              Row(children: [
                Expanded(child: Text(_progress!.message, style: T.strong)),
                Text('${(_progress!.fraction * 100).round()}%', style: T.num(20, color: C.dim)),
              ]),
              const SizedBox(height: 10),
              ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: _progress!.fraction, minHeight: 3)),
              const SizedBox(height: 12),
            ],
            if (_running) Text('Keep the bike switched on and the phone close.', style: T.small),
            if (_result != null)
              Notice(
                kind: _result!.ok ? NoticeKind.ok : NoticeKind.danger,
                title: _result!.ok ? 'Update complete' : 'Update did not finish',
                body: _result!.ok ? 'The simulated controller restarted and now reports ${app.identity?.firmwareKey ?? 'a new version'}.' : _result!.message,
                actions: [Btn('OK', dense: true, onPressed: () => setState(() => _result = null))],
              ),
          ] else if (blocker != null)
            Notice(kind: NoticeKind.warn, title: 'Cannot install yet', body: blocker)
          else ...[
            Text('Simulated controller. Settings are kept; only the program is replaced.', style: T.small),
            const SizedBox(height: 12),
            HoldButton(label: 'Hold to install on the demo bike', onDone: () => _install(app, image)),
          ],
          const SectionLabel('If an update is ever interrupted'),
          Text(
            'A FarDriver controller that loses its program stays in its updater and waits. Keep it powered, reconnect, and send the file again. '
            'The official app can do this too. Settings are stored separately from the program, and your backups stay on this phone.',
            style: T.bodyDim,
          ),
        ],
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check(this.title, this.detail, this.state);
  final String title;
  final String detail;
  final CheckState state;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (state) {
      CheckState.pass => (Icons.check, C.ok),
      CheckState.info => (Icons.remove, C.dim),
      CheckState.warn => (Icons.priority_high, C.warn),
      CheckState.fail => (Icons.close, C.danger),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: color)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: T.strong),
            const SizedBox(height: 2),
            Text(detail, style: T.small),
          ]),
        ),
      ]),
    );
  }
}
