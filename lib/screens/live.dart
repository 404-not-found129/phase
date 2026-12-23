import 'dart:math' as math;

import 'package:fardriver/fardriver.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'service.dart';
import 'shell.dart';

class LiveScreen extends StatelessWidget {
  const LiveScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!app.connected) {
      return TabBody(children: [
        const TabHeader('Live'),
        Empty(
          title: 'Nothing to show yet',
          body: 'Connect to a bike to see speed, power, current and temperatures as they happen.',
          actions: [
            Btn.primary('Go to garage', onPressed: () => Tabs.open(context, Tabs.garage)),
            if (!app.connecting) Btn('Open the demo bike', onPressed: () => app.connect(app.demoBike())),
          ],
        ),
      ]);
    }
    return Ticker(
      every: const Duration(milliseconds: 500),
      builder: (context) => ValueListenableBuilder<Telemetry?>(
        valueListenable: app.live,
        builder: (context, t, _) => _Body(app: app, t: t),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.app, required this.t});
  final AppState app;
  final Telemetry? t;

  @override
  Widget build(BuildContext context) {
    final t = this.t;
    final img = app.current;
    if (t == null || img == null) {
      return const TabBody(children: [TabHeader('Live'), Padding(padding: EdgeInsets.only(top: 40), child: Text('Waiting for data…', style: T.bodyDim))]);
    }
    final stale = app.stale;
    final speed = app.speedFor(t.motorRpm);
    final lineLimit = math.max(img.valueOf('line_current') ?? 0, img.valueOf('boost_line') ?? 0);
    final phaseLimit = img.valueOf('phase_current');
    final fullWatts = math.max(1.0, lineLimit * t.volts);
    final phase = math.max(t.phaseA, t.phaseC);
    final mosLimit = img.valueOf('mos_temp_limit'), motorLimit = img.valueOf('motor_temp_limit');

    double? throttlePct;
    final lo = img.valueOf('throttle_low'), hi = img.valueOf('throttle_high');
    if (t.throttleVolts != null && lo != null && hi != null && hi > lo) {
      throttlePct = ((t.throttleVolts! - lo) / (hi - lo)).clamp(0.0, 1.0) * 100;
    }

    Color heat(double? now, double? limit) {
      if (now == null || limit == null || limit <= 0) return C.text;
      if (now >= limit) return C.danger;
      return now >= limit - 15 ? C.warn : C.text;
    }

    return TabBody(children: [
      const TabHeader('Live'),
      for (final f in t.faults)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Notice(kind: NoticeKind.danger, title: 'Fault ${f.code}: ${f.title}', body: f.advice),
        ),
      Opacity(
        opacity: stale ? 0.45 : 1,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Panel(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Tag('Mode ${t.mode}', color: C.text),
                if (t.brake) const Padding(padding: EdgeInsets.only(left: 6), child: Tag('Brake', color: C.warn)),
                if (t.reverse) const Padding(padding: EdgeInsets.only(left: 6), child: Tag('Reverse', color: C.warn)),
                const Spacer(),
                if (stale) Text('NO DATA', style: T.label.copyWith(color: C.warn)) else if (app.settings.advanced) Text('${app.session?.frameRate.round() ?? 0} FRAMES/S', style: T.label),
              ]),
              const SizedBox(height: 6),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(speed == null ? fmtInt(t.motorRpm.abs()) : speed.round().toString(), style: T.num(speed == null ? 84 : 116)),
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 14),
                  child: Text(speed == null ? 'RPM' : app.speedUnit, style: T.bodyDim.copyWith(fontWeight: FontWeight.w500)),
                ),
                const Spacer(),
                if (speed != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(fmtInt(t.motorRpm.abs()), style: T.num(30, color: C.dim)),
                      const SizedBox(height: 3),
                      const Text('MOTOR RPM', style: T.label),
                    ]),
                  ),
              ]),
              const SizedBox(height: 6),
              SizedBox(height: 22, child: CustomPaint(painter: _PowerBar((t.watts / fullWatts).clamp(-1.0, 1.0)))),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Text(fmtNum(t.watts / 1000, 2), style: T.num(32, color: t.watts < -20 ? C.ok : C.text)),
                const SizedBox(width: 5),
                Text(t.watts < -20 ? 'kW regen' : 'kW', style: T.small),
                const Spacer(),
                Text('of ${fmtNum(fullWatts / 1000, 1)} kW limit', style: T.small.copyWith(color: C.faint)),
              ]),
            ]),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _Tile('Battery', fmtNum(t.volts), 'V', t.chargePct == null ? 'Cuts out at ${fmtNum(img.valueOf('low_voltage') ?? 0, 0)} V' : '${t.chargePct}% charge')),
            const SizedBox(width: 10),
            Expanded(child: _Tile('Battery current', fmtNum(t.amps), 'A', 'Limit ${fmtNum(img.valueOf('line_current') ?? 0, 0)} A')),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _Tile('Motor current', fmtNum(phase, 0), 'A', phaseLimit == null ? '' : 'Limit ${fmtNum(phaseLimit, 0)} A')),
            const SizedBox(width: 10),
            Expanded(
              child: _Tile('Throttle', throttlePct == null ? '–' : fmtNum(throttlePct, 0), '%',
                  t.throttleVolts == null ? '' : '${fmtNum(t.throttleVolts!, 2)} V at the sensor'),
            ),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: _Tile('Controller', t.controllerTempC == null ? '–' : fmtNum(t.controllerTempC!, 0), '°C',
                  mosLimit == null ? '' : 'Cuts back at ${fmtNum(mosLimit, 0)} °C',
                  color: heat(t.controllerTempC, mosLimit)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Tile('Motor', t.motorTempC == null ? '–' : fmtNum(t.motorTempC!, 0), '°C',
                  t.motorTempC == null ? 'No sensor reading' : (motorLimit == null ? '' : 'Cuts back at ${fmtNum(motorLimit, 0)} °C'),
                  color: heat(t.motorTempC, motorLimit)),
            ),
          ]),
          const SizedBox(height: 10),
          Panel(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Expanded(child: Text('POWER, LAST 30 SECONDS', style: T.label)),
                Text('peak ${fmtNum(app.trace.fold<double>(0, (m, p) => math.max(m, p.kw)), 2)} kW', style: T.small.copyWith(color: C.faint)),
              ]),
              const SizedBox(height: 10),
              SizedBox(height: 64, child: CustomPaint(painter: _Trace(app.trace, fullWatts / 1000))),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      _Recorder(app: app),
      if (app.sim != null) _SimControls(app: app),
    ]);
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value, this.unit, this.sub, {this.color = C.text});
  final String label;
  final String value;
  final String unit;
  final String sub;
  final Color color;

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(), style: T.label),
          const SizedBox(height: 9),
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Text(value, style: T.num(38, color: color)),
            const SizedBox(width: 5),
            Text(unit, style: T.small),
          ]),
          const SizedBox(height: 6),
          Text(sub, style: T.small.copyWith(color: C.faint, fontSize: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      );
}

/// Power as a row of blocks, like a bar-graph tachometer.
class _PowerBar extends CustomPainter {
  _PowerBar(this.fraction);
  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    const n = 40;
    const gap = 2.5;
    final w = (size.width - gap * (n - 1)) / n;
    final lit = (fraction.abs() * n).round();
    final on = Paint()..color = fraction < 0 ? C.ok : C.accent;
    final off = Paint()..color = C.line;
    final hot = Paint()..color = const Color(0xFF3A2A22);
    for (var i = 0; i < n; i++) {
      final r = Rect.fromLTWH(i * (w + gap), 0, w, size.height);
      canvas.drawRect(r, i < lit ? on : (i >= n * 0.875 ? hot : off));
    }
  }

  @override
  bool shouldRepaint(_PowerBar old) => old.fraction != fraction;
}

class _Trace extends CustomPainter {
  _Trace(this.points, this.full);
  final List<TracePoint> points;
  final double full;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = C.line
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height - 0.5), Offset(size.width, size.height - 0.5), grid);
    canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), grid..color = const Color(0xFF1F2125));
    if (points.length < 2) return;
    final t1 = points.last.t, t0 = t1 - 30;
    final top = math.max(full, 0.1);
    final path = Path();
    var started = false;
    for (final p in points) {
      if (p.t < t0) continue;
      final x = (p.t - t0) / 30 * size.width;
      final y = size.height - (p.kw.clamp(0.0, top) / top) * (size.height - 2) - 1;
      if (started) {
        path.lineTo(x, y);
      } else {
        path.moveTo(x, y);
        started = true;
      }
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = C.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_Trace old) => true;
}

class _Recorder extends StatelessWidget {
  const _Recorder({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(children: [
          if (app.logging) const Padding(padding: EdgeInsets.only(right: 10), child: Dot(C.danger, size: 9)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(app.logging ? 'Recording  ${fmtDuration(app.logElapsed)}' : 'Record this session', style: T.strong),
              const SizedBox(height: 2),
              Text(app.logging ? '${fmtInt(app.logRows)} rows so far' : 'Speed, power and temperatures, saved as a spreadsheet file.', style: T.small),
            ]),
          ),
          const SizedBox(width: 8),
          if (app.logging)
            Btn('Stop', dense: true, onPressed: () async {
              await app.stopLog();
              if (context.mounted) {
                toast(context, 'Saved. Find it under Service, Ride logs.');
              }
            })
          else ...[
            Btn.quiet('Logs', dense: true, onPressed: () => RideLogsPage.open(context)),
            Btn('Record', dense: true, onPressed: app.startLog),
          ],
        ]),
      );
}

class _SimControls extends StatefulWidget {
  const _SimControls({required this.app});
  final AppState app;

  @override
  State<_SimControls> createState() => _SimControlsState();
}

class _SimControlsState extends State<_SimControls> {
  @override
  Widget build(BuildContext context) {
    final sim = widget.app.sim!;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Simulator controls'),
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('Throttle', style: T.strong)),
            Text('${(sim.throttle * 100).round()}%', style: T.num(20, color: C.dim)),
          ]),
          Slider(value: sim.throttle, onChanged: (v) => setState(() => sim.throttle = v)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: Segmented<int>(
                values: const [1, 2, 3],
                labels: const ['Mode 1', 'Mode 2', 'Mode 3'],
                selected: sim.mode,
                onChanged: (m) => setState(() => sim.mode = m),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Btn(sim.brake ? 'Release brake' : 'Hold brake', dense: true, onPressed: () => setState(() => sim.brake = !sim.brake))),
            const SizedBox(width: 8),
            Expanded(
              child: Btn(sim.faultBits == 0 ? 'Trip a fault' : 'Clear the fault',
                  dense: true, onPressed: () => setState(() => sim.faultBits = sim.faultBits == 0 ? 1 << 7 : 0)),
            ),
          ]),
        ]),
      ),
    ]);
  }
}
