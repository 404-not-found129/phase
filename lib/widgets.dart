import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A flat bordered surface. The basic building block of every screen.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap, this.color = C.surface, this.border = C.line});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color color;
  final Color border;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8), border: Border.all(color: border)),
      child: child,
    );
    if (onTap == null) return box;
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: box);
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing, this.top = 28});
  final String text;
  final Widget? trailing;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: top, bottom: 10),
        child: Row(children: [
          Expanded(child: Text(text.toUpperCase(), style: T.label)),
          ?trailing,
        ]),
      );
}

enum BtnKind { primary, secondary, danger, quiet }

class Btn extends StatelessWidget {
  const Btn(this.label, {super.key, this.onPressed, this.kind = BtnKind.secondary, this.icon, this.expand = false, this.busy = false, this.dense = false});
  const Btn.primary(this.label, {super.key, this.onPressed, this.icon, this.expand = false, this.busy = false, this.dense = false}) : kind = BtnKind.primary;
  const Btn.danger(this.label, {super.key, this.onPressed, this.icon, this.expand = false, this.busy = false, this.dense = false}) : kind = BtnKind.danger;
  const Btn.quiet(this.label, {super.key, this.onPressed, this.icon, this.expand = false, this.busy = false, this.dense = false}) : kind = BtnKind.quiet;

  final String label;
  final VoidCallback? onPressed;
  final BtnKind kind;
  final IconData? icon;
  final bool expand;
  final bool busy;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final off = onPressed == null || busy;
    final (bg, fg, edge) = switch (kind) {
      BtnKind.primary => (C.accent, C.accentInk, C.accent),
      BtnKind.secondary => (Colors.transparent, C.text, C.lineStrong),
      BtnKind.danger => (Colors.transparent, C.danger, C.danger),
      BtnKind.quiet => (Colors.transparent, C.dim, Colors.transparent),
    };
    final content = Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      if (busy)
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: fg)),
        )
      else if (icon != null)
        Padding(padding: const EdgeInsets.only(right: 8), child: Icon(icon, size: 18, color: fg)),
      Flexible(
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontFamily: T.ui, fontSize: dense ? 14 : 15, fontWeight: FontWeight.w600, color: fg, height: 1.1)),
      ),
    ]);
    return Opacity(
      opacity: off ? 0.4 : 1,
      child: Semantics(
        button: true,
        enabled: !off,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: off ? null : onPressed,
          child: Container(
            height: dense ? 38 : 48,
            width: expand ? double.infinity : null,
            padding: EdgeInsets.symmetric(horizontal: kind == BtnKind.quiet ? 10 : (dense ? 14 : 18)),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8), border: Border.all(color: edge)),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Small outlined status word.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.color = C.dim});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: color.withValues(alpha: 0.55))),
        child: Text(text.toUpperCase(), style: T.label.copyWith(color: color, fontSize: 10.5, letterSpacing: 0.8)),
      );
}

class Dot extends StatelessWidget {
  const Dot(this.color, {super.key, this.size = 8});
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => Container(width: size, height: size, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

enum NoticeKind { info, ok, warn, danger }

/// A message with a coloured rule down its left edge.
class Notice extends StatelessWidget {
  const Notice({super.key, this.kind = NoticeKind.info, this.title, this.body, this.actions = const [], this.child, this.rule});
  final NoticeKind kind;
  final String? title;
  final String? body;
  final List<Widget> actions;
  final Widget? child;

  /// Overrides the colour of the left rule.
  final Color? rule;

  static Color colorOf(NoticeKind k) => switch (k) {
        NoticeKind.info => C.lineStrong,
        NoticeKind.ok => C.ok,
        NoticeKind.warn => C.warn,
        NoticeKind.danger => C.danger,
      };

  @override
  Widget build(BuildContext context) {
    final c = rule ?? colorOf(kind);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.line), borderRadius: BorderRadius.circular(8)),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(width: 3, color: c),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 12, 14, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (title != null) Text(title!, style: T.strong),
                  if (body != null) Padding(padding: EdgeInsets.only(top: title == null ? 0 : 3), child: Text(body!, style: T.small.copyWith(fontSize: 14))),
                  if (child != null) Padding(padding: const EdgeInsets.only(top: 8), child: child!),
                  if (actions.isNotEmpty)
                    Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One line of "name ........ value".
class KV extends StatelessWidget {
  const KV(this.k, this.v, {super.key, this.mono = false, this.valueColor, this.last = false});
  final String k;
  final String v;
  final bool mono;
  final Color? valueColor;
  final bool last;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(k, style: T.bodyDim)),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(v,
                textAlign: TextAlign.right,
                style: (mono ? T.mono.copyWith(fontSize: 13.5) : T.body).copyWith(color: valueColor ?? C.text)),
          ),
        ]),
      );
}

class Empty extends StatelessWidget {
  const Empty({super.key, required this.title, required this.body, this.actions = const []});
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 40, 4, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 28, height: 3, color: C.lineStrong),
          const SizedBox(height: 18),
          Text(title, style: T.title.copyWith(fontSize: 22)),
          const SizedBox(height: 8),
          Text(body, style: T.bodyDim),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 22),
            Wrap(spacing: 10, runSpacing: 10, children: actions),
          ],
        ]),
      );
}

/// Two- or three-way switch drawn as one bordered strip.
class Segmented<V> extends StatelessWidget {
  const Segmented({super.key, required this.values, required this.labels, required this.selected, required this.onChanged, this.height = 40});
  final List<V> values;
  final List<String> labels;
  final V? selected;
  final ValueChanged<V>? onChanged;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: C.line), color: C.surface),
        padding: const EdgeInsets.all(3),
        child: Row(children: [
          for (var i = 0; i < values.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onChanged == null ? null : () => onChanged!(values[i]),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: values[i] == selected ? C.raised : Colors.transparent,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: values[i] == selected ? C.lineStrong : Colors.transparent),
                  ),
                  child: Text(labels[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.strong.copyWith(fontSize: 14, color: values[i] == selected ? C.text : C.dim)),
                ),
              ),
            ),
        ]),
      );
}

/// Has to be held down to fire, so a pocket tap cannot write to the bike.
class HoldButton extends StatefulWidget {
  const HoldButton({super.key, required this.label, required this.onDone, this.enabled = true, this.color = C.accent, this.ink = C.accentInk});
  final String label;
  final VoidCallback onDone;
  final bool enabled;
  final Color color;
  final Color ink;

  @override
  State<HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<HoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) {
        widget.onDone();
        _c.value = 0;
      }
    });

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: widget.enabled ? 1 : 0.4,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: widget.enabled ? (_) => _c.forward() : null,
          onTapUp: (_) => _c.reverse(),
          onTapCancel: () => _c.reverse(),
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) => Container(
              height: 52,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: widget.color)),
              child: Stack(children: [
                FractionallySizedBox(widthFactor: _c.value, child: Container(color: widget.color)),
                Center(
                  child: Text(widget.label,
                      style: T.strong.copyWith(color: _c.value > 0.5 ? widget.ink : widget.color, fontSize: 15.5)),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// Page frame used by every pushed screen.
class SubPage extends StatelessWidget {
  const SubPage({super.key, required this.title, required this.children, this.bottom, this.actions = const []});
  final String title;
  final List<Widget> children;
  final Widget? bottom;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: actions,
          leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).maybePop()),
          bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider(height: 1, thickness: 1, color: C.line)),
        ),
        body: SafeArea(
          child: Column(children: [
            Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 28), children: children)),
            if (bottom != null)
              Container(
                decoration: const BoxDecoration(color: C.bg, border: Border(top: BorderSide(color: C.line))),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: bottom,
              ),
          ]),
        ),
      );
}

Future<R?> showSheet<R>(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<R>(
      context: context,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 34, height: 3, margin: const EdgeInsets.only(bottom: 16), color: C.lineStrong)),
            Flexible(child: builder(context)),
          ]),
        ),
      ),
    );

Future<bool> confirm(BuildContext context, {required String title, required String body, String yes = 'Continue', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        Btn.quiet('Cancel', dense: true, onPressed: () => Navigator.pop(context, false)),
        danger
            ? Btn.danger(yes, dense: true, onPressed: () => Navigator.pop(context, true))
            : Btn.primary(yes, dense: true, onPressed: () => Navigator.pop(context, true)),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> askText(BuildContext context, {required String title, String initial = '', String hint = '', String yes = 'Save'}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        style: T.body,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        Btn.quiet('Cancel', dense: true, onPressed: () => Navigator.pop(context)),
        Btn.primary(yes, dense: true, onPressed: () => Navigator.pop(context, c.text.trim())),
      ],
    ),
  );
}

void toast(BuildContext context, String message) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 3)));
}

/// Rebuilds its child on a slow clock, for "3 min ago" style text.
class Ticker extends StatefulWidget {
  const Ticker({super.key, required this.builder, this.every = const Duration(seconds: 1)});
  final WidgetBuilder builder;
  final Duration every;
  @override
  State<Ticker> createState() => _TickerState();
}

class _TickerState extends State<Ticker> {
  late final Timer _t = Timer.periodic(widget.every, (_) => setState(() {}));
  @override
  void initState() {
    super.initState();
    _t.isActive;
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

enum StepMark { done, current, waiting, failed }

/// One numbered step in a checklist, joined to the next by a hairline.
class StepRow extends StatelessWidget {
  const StepRow({super.key, required this.n, required this.title, required this.state, required this.child, this.last = false});
  final int n;
  final String title;
  final StepMark state;
  final Widget child;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final color = switch (state) { StepMark.done => C.ok, StepMark.current => C.accent, StepMark.failed => C.danger, StepMark.waiting => C.lineStrong };
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Column(children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: color, width: 1.5)),
            child: state == StepMark.done
                ? Icon(Icons.check, size: 14, color: color)
                : (state == StepMark.failed
                    ? Icon(Icons.close, size: 14, color: color)
                    : Text('$n', style: T.num(14, color: state == StepMark.current ? C.text : C.faint))),
          ),
          if (!last) Expanded(child: Container(width: 1, color: C.line, margin: const EdgeInsets.symmetric(vertical: 4))),
        ]),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: last ? 12 : 24, top: 1),
            child: Opacity(
              opacity: state == StepMark.waiting ? 0.5 : 1,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: T.strong.copyWith(fontSize: 16)),
                const SizedBox(height: 5),
                child,
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
