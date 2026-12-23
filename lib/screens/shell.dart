import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'garage.dart';
import 'live.dart';
import 'profiles.dart';
import 'service.dart';
import 'tune.dart';

/// Lets any screen switch tabs.
class Tabs extends InheritedWidget {
  const Tabs({super.key, required this.go, required super.child});
  final ValueChanged<int> go;

  static const garage = 0, live = 1, tune = 2, profiles = 3, service = 4;

  static void open(BuildContext context, int tab) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    context.getInheritedWidgetOfExactType<Tabs>()?.go(tab);
  }

  @override
  bool updateShouldNotify(Tabs old) => false;
}

class Shell extends StatefulWidget {
  const Shell({super.key, this.initialTab = 0});
  final int initialTab;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  late int _tab = widget.initialTab;
  StreamSubscription<String>? _notices;
  AppState? _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!identical(app, _app)) {
      _app = app;
      _notices?.cancel();
      _notices = app.notices.listen((m) {
        if (mounted) toast(context, m);
      });
    }
    app.services.keepAwake(_tab == Tabs.live && app.connected);
  }

  @override
  void dispose() {
    _notices?.cancel();
    super.dispose();
  }

  void _go(int i) {
    setState(() => _tab = i);
    final app = AppScope.read(context);
    app.services.keepAwake(i == Tabs.live && app.connected);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Tabs(
      go: _go,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: switch (_tab) {
            Tabs.garage => const GarageScreen(),
            Tabs.live => const LiveScreen(),
            Tabs.tune => const TuneScreen(),
            Tabs.profiles => const ProfilesScreen(),
            _ => const ServiceScreen(),
          },
        ),
        bottomNavigationBar: _Nav(tab: _tab, onTap: _go, tuneMark: app.trialActive || app.draft.isNotEmpty),
      ),
    );
  }
}

class _Nav extends StatelessWidget {
  const _Nav({required this.tab, required this.onTap, required this.tuneMark});
  final int tab;
  final ValueChanged<int> onTap;
  final bool tuneMark;

  static const _items = [
    (Icons.two_wheeler, 'Garage'),
    (Icons.speed_outlined, 'Live'),
    (Icons.tune, 'Tune'),
    (Icons.layers_outlined, 'Profiles'),
    (Icons.build_outlined, 'Service'),
  ];

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(color: C.bg, border: Border(top: BorderSide(color: C.line))),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 60,
            child: Row(children: [
              for (var i = 0; i < _items.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == tab,
                    label: _items[i].$2,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onTap(i),
                      child: Column(children: [
                        Container(height: 2, width: 28, color: i == tab ? C.accent : Colors.transparent),
                        const Spacer(),
                        Stack(clipBehavior: Clip.none, children: [
                          Icon(_items[i].$1, size: 23, color: i == tab ? C.text : C.faint),
                          if (i == Tabs.tune && tuneMark) const Positioned(right: -5, top: -1, child: Dot(C.accent, size: 7)),
                        ]),
                        const SizedBox(height: 5),
                        ExcludeSemantics(
                          child: Text(_items[i].$2,
                              style: TextStyle(
                                  fontFamily: T.ui,
                                  fontSize: 11.5,
                                  height: 1,
                                  fontWeight: i == tab ? FontWeight.w600 : FontWeight.w500,
                                  color: i == tab ? C.text : C.faint)),
                        ),
                        const Spacer(),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      );
}

/// Title row shared by the five tabs, with the link state at the right.
class TabHeader extends StatelessWidget {
  const TabHeader(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 18, 0, 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(child: Text(title, style: T.title)),
          trailing ?? const LinkChip(),
        ]),
      );
}

class LinkChip extends StatelessWidget {
  const LinkChip({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final (color, text) = switch (app.conn) {
      Conn.ready => app.stale ? (C.warn, 'No data') : (C.ok, app.bike?.demo == true ? 'Demo' : 'Connected'),
      Conn.searching || Conn.connecting || Conn.reading => (C.warn, 'Connecting'),
      Conn.failed => (C.danger, 'Not connected'),
      Conn.offline => (C.faint, 'Not connected'),
    };
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Tabs.open(context, Tabs.garage),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Dot(color, size: 7),
          const SizedBox(width: 7),
          Text(text, style: T.small.copyWith(color: C.dim, fontWeight: FontWeight.w500)),
        ]),
      ),
    );
  }
}

/// Scrolling body used by every tab.
class TabBody extends StatelessWidget {
  const TabBody({super.key, required this.children, this.bottom});
  final List<Widget> children;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 28), children: children)),
        ?bottom,
      ]);
}
