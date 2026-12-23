import 'dart:math' as math;

import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/limits_text.dart';
import '../theme.dart';
import '../widgets.dart';

List<Widget> advancedTune(BuildContext context, AppState app, {required bool locked}) => [_Advanced(app: app, locked: locked)];

String _valueOnly(Field f, int raw) {
  final s = f.formatRaw(raw);
  return f.unit.isNotEmpty && s.endsWith(f.unit) ? s.substring(0, s.length - f.unit.length).trim() : s;
}

bool _isCurvePoint(Field f) => RegExp(r'^(power|regen)_\d+$').hasMatch(f.id);

class _Advanced extends StatefulWidget {
  const _Advanced({required this.app, required this.locked});
  final AppState app;
  final bool locked;

  @override
  State<_Advanced> createState() => _AdvancedState();
}

class _AdvancedState extends State<_Advanced> {
  String _query = '';
  bool _everything = false;

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final img = app.current!;
    final q = _query.trim().toLowerCase();

    bool show(Field f) {
      if (!img.has(f)) return false;
      if (q.isNotEmpty) return f.name.toLowerCase().contains(q) || f.group.title.toLowerCase().contains(q);
      if (_isCurvePoint(f)) return false;
      return _everything || f.editable;
    }

    final sections = <Widget>[];
    for (final g in Group.values) {
      final list = fields.where((f) => f.group == g && show(f)).toList();
      // Memory order scatters the three modes; reading order is kinder.
      if (g == Group.modes) list.sort((a, b) => a.name.compareTo(b.name));
      final curve = q.isEmpty && (g == Group.curve || g == Group.regen);
      if (list.isEmpty && !curve) continue;
      sections.add(SectionLabel(g.title, top: 24));
      if (curve) {
        sections.add(Padding(
          padding: EdgeInsets.only(bottom: list.isEmpty ? 0 : 8),
          child: _CurveCard(app: app, kind: g == Group.curve ? CurveKind.power : CurveKind.regen, locked: widget.locked),
        ));
      }
      if (list.isNotEmpty) {
        sections.add(Panel(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (var i = 0; i < list.length; i++) _FieldRow(app: app, f: list[i], locked: widget.locked, last: i == list.length - 1),
          ]),
        ));
      }
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 2),
      TextField(
        style: T.body,
        onChanged: (v) => setState(() => _query = v),
        decoration: const InputDecoration(hintText: 'Search settings', prefixIcon: Icon(Icons.search, size: 20, color: C.faint), prefixIconConstraints: BoxConstraints(minWidth: 40)),
      ),
      const SizedBox(height: 10),
      Segmented<bool>(
        values: const [false, true],
        labels: const ['Can be changed', 'Everything'],
        selected: _everything,
        onChanged: (v) => setState(() => _everything = v),
        height: 36,
      ),
      if (sections.isEmpty) const Padding(padding: EdgeInsets.only(top: 28), child: Text('No setting matches that.', style: T.bodyDim)),
      ...sections,
    ]);
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({required this.app, required this.f, required this.locked, required this.last});
  final AppState app;
  final Field f;
  final bool locked;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final img = app.current!;
    final drafted = f.id.isNotEmpty && app.isDrafted(f.id);
    final why = app.policy == null ? f.lock?.reason : app.policy!.whyUnavailable(f, img);
    final canEdit = !locked && f.editable && why == null;
    final raw = drafted ? app.draft[f.id]! : img.raw(f)!;
    final stockRaw = app.stock?.raw(f);
    final offStock = f.editable && stockRaw != null && stockRaw != raw;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => canEdit ? showFieldEditor(context, f) : _explain(context, why),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(f.name, style: T.body.copyWith(color: f.editable ? C.text : C.dim)),
              if (drafted)
                Text('On the bike: ${f.formatRaw(img.raw(f)!)}', style: T.small.copyWith(fontSize: 12.5))
              else if (offStock)
                Text('${app.refName}: ${f.formatRaw(stockRaw)}', style: T.small.copyWith(fontSize: 12.5, color: C.faint)),
            ]),
          ),
          const SizedBox(width: 10),
          Text(f.formatRaw(raw), style: T.mono.copyWith(fontSize: 13.5, color: drafted ? C.accent : (f.editable ? C.text : C.dim))),
          const SizedBox(width: 6),
          Icon(canEdit ? Icons.chevron_right : Icons.lock_outline, size: canEdit ? 20 : 14, color: C.faint),
          if (!canEdit) const SizedBox(width: 4),
        ]),
      ),
    );
  }

  void _explain(BuildContext context, String? why) {
    final img = app.current!;
    showSheet<void>(
      context,
      (context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(f.name, style: T.heading),
        const SizedBox(height: 6),
        Text(f.format(img[f.addr]!), style: T.num(34)),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(padding: EdgeInsets.only(top: 2, right: 8), child: Icon(Icons.lock_outline, size: 15, color: C.dim)),
          Expanded(
            child: Text(
              locked && f.editable && why == null ? 'Tuning is locked for this controller until the checks have been run.' : (why ?? 'Read-only.'),
              style: T.bodyDim,
            ),
          ),
        ]),
        const SizedBox(height: 14),
        Text(
          'Address 0x${f.addr.toRadixString(16).toUpperCase().padLeft(2, '0')}'
          '${f.bits == 16 ? '' : ', bits ${f.lo}–${f.lo + f.bits - 1}'}'
          '   raw 0x${img[f.addr]!.toRadixString(16).toUpperCase().padLeft(4, '0')}',
          style: T.mono.copyWith(color: C.faint, fontSize: 12.5),
        ),
      ]),
    );
  }
}

Future<void> showFieldEditor(BuildContext context, Field f) => showSheet<void>(context, (context) => _FieldEditor(f: f));

class _FieldEditor extends StatelessWidget {
  const _FieldEditor({required this.f});
  final Field f;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final img = app.current, pol = app.policy;
    if (img == null || pol == null) return const SizedBox.shrink();
    final e = f.edit!;
    final raw = app.rawNow(f);
    final onBike = img.raw(f)!;
    final stockRaw = pol.factory.raw(f);
    final r = pol.rangeFor(f);
    final tier = switch (e.tier) {
      Tier.comfort => ('Feel', C.dim),
      Tier.ride => ('Ride', C.dim),
      Tier.power => ('Power', C.warn),
    };

    Widget body;
    if (e.options != null) {
      body = Column(children: [
        for (final o in e.options!.where((o) => o.selectable || o.raw == onBike))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Panel(
              color: C.surface,
              border: o.raw == raw ? C.accent : C.line,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              onTap: o.selectable ? () => app.setDraft(f.id, o.raw) : null,
              child: Row(children: [
                Expanded(child: Text(o.label, style: T.strong.copyWith(color: o.selectable ? C.text : C.faint))),
                if (o.raw == onBike) const Tag('On the bike'),
              ]),
            ),
          ),
      ]);
    } else if (r != null) {
      final v = f.decode(raw).clamp(r.min, r.max).toDouble();
      void set(double x) {
        final snapped = (((x - r.min) / r.step).round() * r.step + r.min).clamp(r.min, r.max).toDouble();
        app.setDraft(f.id, f.encode(snapped));
      }

      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          _Step(icon: Icons.remove, onTap: v > r.min ? () => set(v - r.step) : null),
          Expanded(
            child: Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Text(_valueOnly(f, raw), style: T.num(56, color: raw == onBike ? C.text : C.accent)),
              if (f.unit.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6), child: Text(f.unit, style: T.bodyDim)),
            ]),
          ),
          _Step(icon: Icons.add, onTap: v < r.max ? () => set(v + r.step) : null),
        ]),
        if (r.max > r.min)
          Slider(
            min: r.min,
            max: r.max,
            divisions: math.min(400, math.max(1, ((r.max - r.min) / r.step).round())),
            value: v,
            onChanged: set,
          ),
        Row(children: [
          Text(_valueOnly(f, f.encode(r.min)), style: T.small.copyWith(color: C.faint)),
          const Spacer(),
          Text(_valueOnly(f, f.encode(r.max)), style: T.small.copyWith(color: C.faint)),
        ]),
      ]);
    } else {
      body = const SizedBox.shrink();
    }

    String? ceiling;
    if (f.id == 'line_current' || f.id == 'boost_line') {
      ceiling = lineCeilingWhy(pol, ref: app.refWord);
    } else if (f.id == 'phase_current' || f.id == 'boost_phase') {
      ceiling = 'The top of this range is the factory boost value, the most this controller was set up to deliver.';
    } else if (f.id == 'high_speed' && r != null && r.max <= pol.stockHighSpeed) {
      ceiling = 'Capped at ${app.refWord}. Going faster is an opt-in under bike settings.';
    } else if (f.id.startsWith('regen_n') || f.id == 'regen_max') {
      ceiling = 'The top of this range follows the charge current in bike settings.';
    }

    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(f.name, style: T.heading)),
          Tag(tier.$1, color: tier.$2),
        ]),
        const SizedBox(height: 6),
        Text(e.help, style: T.small.copyWith(fontSize: 14)),
        const SizedBox(height: 16),
        body,
        if (ceiling != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(ceiling, style: T.small.copyWith(color: C.faint))),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.only(top: 12),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
          child: Row(children: [
            Expanded(
              child: Text(
                'On the bike  ${f.formatRaw(onBike)}${stockRaw == null ? '' : '     ${app.refName}  ${f.formatRaw(stockRaw)}'}',
                style: T.small,
              ),
            ),
            if (stockRaw != null && stockRaw != raw) Btn.quiet(app.referenceIsOldTune ? 'Use old value' : 'Use stock', dense: true, onPressed: () => app.setDraft(f.id, stockRaw)),
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          if (app.isDrafted(f.id)) Expanded(child: Btn('Undo', onPressed: () => app.resetField(f.id))),
          if (app.isDrafted(f.id)) const SizedBox(width: 8),
          Expanded(child: Btn.primary('Done', onPressed: () => Navigator.of(context).pop())),
        ]),
      ]),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onTap == null ? 0.3 : 1,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: C.lineStrong)),
            child: Icon(icon, size: 20, color: C.text),
          ),
        ),
      );
}

// ---- curves ---------------------------------------------------------------

enum CurveKind {
  power('Power curve', 'Share of full current the motor may use at each speed.', 100, '%'),
  regen('Regen curve', 'How hard the motor brakes at each speed while a brake lever is pulled.', 30, '');

  const CurveKind(this.title, this.blurb, this.top, this.unit);
  final String title;
  final String blurb;
  final double top;
  final String unit;

  String idAt(int rpm) => this == power ? powerCurveId(rpm) : regenCurveId(rpm);

  /// What is plotted: percent for power, braking strength for regen.
  double plot(double value) => this == power ? value : -value;
  double unplot(double y) => this == power ? y : -y;
}

class _CurveData {
  _CurveData(AppState app, this.kind) {
    final pol = app.policy!, img = app.current!;
    final lim = pol.factoryLimiter;
    rpms = [for (final r in curveRpms) if (r - 500 < lim || lim <= 0) r];
    now = [for (final r in rpms) kind.plot(app.valueNow(kind.idAt(r)))];
    onBike = [for (final r in rpms) kind.plot(img.valueOf(kind.idAt(r)) ?? 0)];
    stock = [for (final r in rpms) kind.plot(pol.factory.valueOf(kind.idAt(r)) ?? 0)];
    ranges = [for (final r in rpms) pol.rangeFor(field(kind.idAt(r)))];
    final rated = pol.factory.valueOf('rated_speed') ?? 0;
    marker = kind == CurveKind.power && rated >= 500 && rated <= rpms.last ? (rated - 500) / 500 : null;
  }

  final CurveKind kind;
  late final List<int> rpms;
  late final List<double> now, onBike, stock;
  late final List<Range?> ranges;
  late final double? marker;
}

class _CurveCard extends StatelessWidget {
  const _CurveCard({required this.app, required this.kind, required this.locked});
  final AppState app;
  final CurveKind kind;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    if (app.policy == null) return const SizedBox.shrink();
    final d = _CurveData(app, kind);
    final edited = d.rpms.any((r) => app.isDrafted(kind.idAt(r)));
    return Panel(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CurveEditorPage(kind: kind, locked: locked))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(kind.title, style: T.strong.copyWith(fontSize: 16))),
          if (edited) const Padding(padding: EdgeInsets.only(right: 8), child: Tag('Edited', color: C.accent)),
          Text(locked ? 'View' : 'Edit', style: T.small.copyWith(color: C.text, fontWeight: FontWeight.w600)),
          const Icon(Icons.chevron_right, size: 20, color: C.faint),
        ]),
        const SizedBox(height: 10),
        SizedBox(height: 72, child: CustomPaint(painter: _CurvePainter(d, labels: false))),
      ]),
    );
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(this.d, {this.selected, this.labels = true});
  final _CurveData d;
  final int? selected;
  final bool labels;

  static const _left = 40.0, _bottom = 20.0, _topPad = 10.0, _right = 12.0;

  static Rect plotArea(Size s, bool labels) =>
      labels ? Rect.fromLTRB(_left, _topPad, s.width - _right, s.height - _bottom) : Rect.fromLTRB(2, 4, s.width - 2, s.height - 2);

  static int indexAt(double dx, Size s, int n) {
    final a = plotArea(s, true);
    return ((dx - a.left) / a.width * (n - 1)).round().clamp(0, n - 1);
  }

  static double valueAt(double dy, Size s, double top) {
    final a = plotArea(s, true);
    return ((a.bottom - dy) / a.height * top).clamp(0.0, top);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final a = plotArea(size, labels);
    final n = d.rpms.length;
    double x(num i) => a.left + (n <= 1 ? 0 : i / (n - 1) * a.width);
    double y(double v) => a.bottom - (v.clamp(0, d.kind.top) / d.kind.top) * a.height;

    final grid = Paint()
      ..color = C.line
      ..strokeWidth = 1;
    for (final g in const [0.0, 0.5, 1.0]) {
      final yy = a.bottom - g * a.height;
      canvas.drawLine(Offset(a.left, yy), Offset(a.right, yy), grid);
      if (labels) _text(canvas, '${(g * d.kind.top).round()}', Offset(a.left - 14, yy), alignRight: true, middle: true);
    }
    if (labels) {
      for (var i = 0; i < n; i++) {
        if (d.rpms[i] % 1000 != 0) continue;
        _text(canvas, '${d.rpms[i] ~/ 1000}k', Offset(x(i), a.bottom + 5), center: true);
      }
    }
    if (d.marker != null) {
      final mx = x(d.marker!);
      final p = Paint()
        ..color = C.lineStrong
        ..strokeWidth = 1;
      for (var yy = a.top; yy < a.bottom; yy += 6) {
        canvas.drawLine(Offset(mx, yy), Offset(mx, math.min(yy + 3, a.bottom)), p);
      }
      if (labels) _text(canvas, 'rated speed', Offset(mx + 5, a.top - 2));
    }

    Path line(List<double> v) {
      final p = Path()..moveTo(x(0), y(v[0]));
      for (var i = 1; i < n; i++) {
        p.lineTo(x(i), y(v[i]));
      }
      return p;
    }

    canvas.drawPath(
        line(d.stock),
        Paint()
          ..color = C.lineStrong
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
    canvas.drawPath(
        line(d.now),
        Paint()
          ..color = C.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round);

    if (!labels) return;
    for (var i = 0; i < n; i++) {
      final c = Offset(x(i), y(d.now[i]));
      final editable = d.ranges[i] != null;
      if (i == selected) {
        canvas.drawCircle(c, 7, Paint()..color = C.accent);
        canvas.drawCircle(c, 3, Paint()..color = C.accentInk);
      } else {
        canvas.drawCircle(c, 4, Paint()..color = C.surface);
        canvas.drawCircle(
            c,
            4,
            Paint()
              ..color = editable ? C.accent : C.lineStrong
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5);
      }
    }
  }

  void _text(Canvas canvas, String s, Offset at, {bool alignRight = false, bool center = false, bool middle = false}) {
    final tp = TextPainter(text: TextSpan(text: s, style: T.label.copyWith(letterSpacing: 0.2, fontSize: 10.5)), textDirection: TextDirection.ltr)..layout();
    var dx = at.dx, dy = at.dy;
    if (alignRight) dx -= tp.width;
    if (center) dx -= tp.width / 2;
    if (middle) dy -= tp.height / 2;
    tp.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(_CurvePainter old) => true;
}

class CurveEditorPage extends StatefulWidget {
  const CurveEditorPage({super.key, required this.kind, required this.locked});
  final CurveKind kind;
  final bool locked;

  @override
  State<CurveEditorPage> createState() => _CurveEditorPageState();
}

class _CurveEditorPageState extends State<CurveEditorPage> {
  int _sel = 0;

  void _set(AppState app, _CurveData d, int i, double plotted) {
    final r = d.ranges[i];
    if (r == null || widget.locked) return;
    final kind = widget.kind;
    const step = 5.0;
    var v = (plotted / step).round() * step;
    // Plotted limits of this point.
    double lo(Range x) => math.min(kind.plot(x.min), kind.plot(x.max));
    double hi(Range x) => math.max(kind.plot(x.min), kind.plot(x.max));
    v = v.clamp(lo(r), hi(r)).toDouble();

    final out = <String, int>{};
    void put(int j, double value) {
      final f = field(kind.idAt(d.rpms[j]));
      final stockRaw = app.policy!.factory.raw(f);
      final raw = f.encode(kind.unplot(value));
      // Landing within half a step of stock means stock, so odd factory
      // values such as 98% can be returned to exactly.
      out[f.id] = stockRaw != null && (f.decode(stockRaw) - kind.unplot(value)).abs() < step / 2 ? stockRaw : raw;
    }

    if (kind == CurveKind.power) {
      // The curve may never rise with speed: earlier points are lifted to
      // meet this one and later points are pressed down under it.
      for (var j = 0; j < i; j++) {
        final rj = d.ranges[j];
        if (rj != null) v = math.min(v, math.max(hi(rj), d.now[j]));
      }
      for (var j = 0; j < d.rpms.length; j++) {
        if (j == i || d.ranges[j] == null) continue;
        if (j < i && d.now[j] < v) put(j, v);
        if (j > i && d.now[j] > v) put(j, v);
      }
    }
    put(i, v);
    app.setDraftMany(out);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final kind = widget.kind;
    if (!app.connected || app.policy == null) {
      return SubPage(title: kind.title, children: const [Empty(title: 'Not connected', body: 'Connect to the bike first.')]);
    }
    final d = _CurveData(app, kind);
    final sel = _sel.clamp(0, d.rpms.length - 1);
    final r = d.ranges[sel];
    final edited = d.rpms.any((x) => app.isDrafted(kind.idAt(x)));
    final speed = app.speedFor(d.rpms[sel].toDouble());
    final allow = app.bike?.limits.allowAboveStockSpeed ?? false;
    final problems = app.violations.where((v) => v.toLowerCase().contains(kind == CurveKind.power ? 'power' : 'regen')).toList();

    String show(double plotted) => kind == CurveKind.power ? '${plotted.round()}%' : (plotted == 0 ? 'Off' : '${plotted.round()}');

    return SubPage(
      title: kind.title,
      children: [
        const SizedBox(height: 14),
        Text(kind.blurb, style: T.bodyDim),
        const SizedBox(height: 12),
        Panel(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
          child: LayoutBuilder(builder: (context, box) {
            final size = Size(box.maxWidth, 250);
            void touch(Offset p) {
              final i = _CurvePainter.indexAt(p.dx, size, d.rpms.length);
              setState(() => _sel = i);
              _set(app, d, i, _CurvePainter.valueAt(p.dy, size, kind.top));
            }

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (e) => setState(() => _sel = _CurvePainter.indexAt(e.localPosition.dx, size, d.rpms.length)),
              onVerticalDragStart: (e) => setState(() => _sel = _CurvePainter.indexAt(e.localPosition.dx, size, d.rpms.length)),
              onVerticalDragUpdate: widget.locked ? null : (e) => touch(Offset(_CurvePainter.plotArea(size, true).left + _selX(size, d), e.localPosition.dy)),
              child: SizedBox(width: size.width, height: size.height, child: CustomPaint(painter: _CurvePainter(d, selected: sel))),
            );
          }),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Container(width: 14, height: 2, color: C.accent),
          const SizedBox(width: 6),
          Text('This tune', style: T.small),
          const SizedBox(width: 16),
          Container(width: 14, height: 2, color: C.lineStrong),
          const SizedBox(width: 6),
          Text(app.refName, style: T.small),
          const Spacer(),
          Text(widget.locked ? 'Read-only' : 'Tap a point, then drag up or down', style: T.small.copyWith(color: C.faint)),
        ]),
        const SizedBox(height: 14),
        Panel(
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${fmtInt(d.rpms[sel])} RPM${speed == null ? '' : '   about ${speed.round()} ${app.speedUnit}'}', style: T.small),
                const SizedBox(height: 6),
                Text(show(d.now[sel]), style: T.num(44, color: d.now[sel] == d.onBike[sel] ? C.text : C.accent)),
                const SizedBox(height: 6),
                Text(r == null ? (app.policy!.odd.contains(d.kind.idAt(d.rpms[sel])) ? 'Outside the range Phase works in on this bike. Left as it is.' : 'At the factory speed limiter. Not adjustable.') : '${app.refName} ${show(d.stock[sel])}     On the bike ${show(d.onBike[sel])}',
                    style: T.small.copyWith(color: C.faint)),
              ]),
            ),
            if (r != null && !widget.locked) ...[
              _Step(icon: Icons.remove, onTap: () => _set(app, d, sel, d.now[sel] - 5)),
              const SizedBox(width: 8),
              _Step(icon: Icons.add, onTap: () => _set(app, d, sel, d.now[sel] + 5)),
            ],
          ]),
        ),
        for (final p in problems) Padding(padding: const EdgeInsets.only(top: 10), child: Notice(kind: NoticeKind.danger, body: p)),
        const SizedBox(height: 12),
        if (kind == CurveKind.power)
          Text(
            allow
                ? 'Raising the curve past rated speed deepens field weakening: more top-end, more heat, and more voltage pushed back if the controller ever cuts out at speed.'
                : 'Points can be lowered from ${app.refWord}, which softens the top end. Raising them past it is an opt-in under bike settings.',
            style: T.small.copyWith(color: C.faint),
          )
        else
          Text('0 is no braking and 30 is the strongest this app sets. The regen current limits still cap what reaches the battery.',
              style: T.small.copyWith(color: C.faint)),
        if (edited && !widget.locked) ...[
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: Btn('Undo curve edits', dense: true, onPressed: () {
              for (final x in d.rpms) {
                if (app.isDrafted(kind.idAt(x))) app.resetField(kind.idAt(x));
              }
            }),
          ),
        ],
      ],
    );
  }

  double _selX(Size size, _CurveData d) {
    final a = _CurvePainter.plotArea(size, true);
    return d.rpms.length <= 1 ? 0 : _sel.clamp(0, d.rpms.length - 1) / (d.rpms.length - 1) * a.width;
  }
}
