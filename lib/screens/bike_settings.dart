import 'package:fardriver/fardriver.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/limits_text.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets.dart';

const moreSpeedRisk = 'Past its rated speed the motor is pushed with field weakening. That makes more heat, and if the controller ever cuts out at high speed '
    'the motor can feed back more voltage than the controller survives. Phase still stops at a depth the manufacturer treats as normal.';

const overclockRisk = 'Past its rated speed the motor is pushed with field weakening, and raising the power curve pushes it harder than the bike was set up for. '
    'That makes a lot of heat, and if the controller ever cuts out at high speed the motor can feed back more voltage than the controller survives.';

const motorCurrentRisk = 'More motor current is more pulling force, and more heat in the motor and its cables. The controller is built for this figure, '
    'but a small motor may not hold it for long. Keep an eye on motor temperature on the Live tab, and back off if it climbs.';

/// Facts about the bike that the controller cannot know, and the limits that
/// follow from them.
class BikeSettingsPage extends StatelessWidget {
  const BikeSettingsPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BikeSettingsPage()));

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final b = app.bike;
    if (b == null) return const SubPage(title: 'Bike settings', children: [Empty(title: 'No bike selected', body: 'Connect to a bike first.')]);
    final pol = app.policy;
    final auto = app.current == null ? null : SpeedCalibration.fromImage(app.current!);

    BikeLimits withLimits({double? Function()? cont, double? Function()? charge, bool? above, bool? motor}) =>
        b.limits.copyWith(batteryContinuousA: cont, batteryChargeA: charge, allowAboveStockSpeed: above, allowFullMotorCurrent: motor);

    return SubPage(
      title: 'Bike settings',
      children: [
        const SectionLabel('Bike', top: 16),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(children: [
            _Row('Name', b.name, onTap: () async {
              final name = await askText(context, title: 'Rename bike', initial: b.name);
              if (name != null && name.isNotEmpty) await app.renameBike(b, name);
            }),
            _Row('Kind', b.kind.label, last: b.demo, onTap: b.demo
                ? null
                : () async {
                    final k = await showSheet<BikeKind>(
                      context,
                      (context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (final k in const [BikeKind.in10, BikeKind.in10pro, BikeKind.other])
                          Padding(padding: const EdgeInsets.only(bottom: 8), child: Btn(k.label, onPressed: () => Navigator.pop(context, k))),
                      ]),
                    );
                    if (k != null) app.updateBike((x) => x.kind = k);
                  }),
            if (!b.demo)
              _Row(
                'Tune found on it',
                switch (b.origin) { Origin.factory => 'Stock', Origin.otherApp => 'From another app', Origin.unknown => 'Not said yet' },
                last: true,
                onTap: () async {
                  final o = await showSheet<Origin>(
                    context,
                    (context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('When Phase first read this bike, was it still on its factory settings?', style: T.bodyDim),
                      const SizedBox(height: 14),
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: Btn('Yes, it was stock', onPressed: () => Navigator.pop(context, Origin.factory))),
                      Btn('No, it had been tuned with another app', onPressed: () => Navigator.pop(context, Origin.otherApp)),
                    ]),
                  );
                  if (o != null) await app.setOrigin(o);
                },
              ),
          ]),
        ),
        const SectionLabel('Battery'),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(children: [
            _Row(
              'Continuous discharge rating',
              b.limits.batteryContinuousA == null ? 'Not set' : '${fmtNum(b.limits.batteryContinuousA!, 0)} A',
              onTap: () async {
                final v = await _askNumber(context, 'Continuous discharge rating', b.limits.batteryContinuousA, 'A',
                    'The current the pack\'s protection board allows continuously. It is on the pack label or in its specification. Leave empty if you do not know it.');
                if (v != null) app.updateBike((x) => x.limits = withLimits(cont: () => v.value));
              },
            ),
            _Row(
              'Largest charge current',
              b.limits.batteryChargeA == null ? 'Not set' : '${fmtNum(b.limits.batteryChargeA!, 0)} A',
              last: true,
              onTap: () async {
                final v = await _askNumber(context, 'Largest charge current', b.limits.batteryChargeA, 'A',
                    'The most current the pack accepts while charging. Regen braking is kept under it. Leave empty if you do not know it.');
                if (v != null) app.updateBike((x) => x.limits = withLimits(charge: () => v.value));
              },
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Text(
          'Phase never invents these. Without a discharge rating, current limits cannot be raised past ${app.refWord}.',
          style: T.small.copyWith(color: C.faint),
        ),
        if (pol != null) ...[
          const SectionLabel('Limits in force'),
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(children: [
              KV('Battery current, up to', '${fmtNum(pol.lineCeiling, 0)} A'),
              KV('Reason', lineCeilingShort(pol, name: app.refName)),
              KV('Motor current, up to', '${fmtNum(pol.phaseCeiling, 0)} A'),
              KV('Fastest mode, up to', '${fmtInt(pol.highSpeedCeiling)} RPM'),
              KV('Regen, up to', '${fmtNum(pol.regenCap, 0)} A', last: true),
            ]),
          ),
          const SizedBox(height: 8),
          Text(
            pol.hardwareRatingConfirmed
                ? 'The controller\'s stored rating matches its model name, so it is trusted as the upper bound.'
                : 'The controller\'s stored rating could not be cross-checked against its model name, so its boost value is used as the upper bound instead.',
            style: T.small.copyWith(color: C.faint),
          ),
        ],
        SectionLabel('Beyond ${app.refWord}'),
        Panel(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Allow more speed than ${app.refWord}', style: T.strong),
                const SizedBox(height: 3),
                Text('Lets the fastest mode go past its ${app.referenceIsOldTune ? 'old' : 'stock'} speed and the power curve be raised at high RPM.', style: T.small),
              ]),
            ),
            Switch(
              value: b.limits.allowAboveStockSpeed,
              onChanged: (on) async {
                if (on) {
                  final ok = await confirm(context,
                      title: 'Allow more speed than ${app.refWord}?',
                      body: moreSpeedRisk,
                      yes: 'Allow');
                  if (!ok) return;
                }
                app.updateBike((x) => x.limits = withLimits(above: on));
              },
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Panel(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Allow full motor current', style: T.strong),
                const SizedBox(height: 3),
                Text(
                  pol?.controllerPhaseMax == null
                      ? 'Not available: the controller\'s own rating could not be confirmed on this bike.'
                      : 'Lets motor current go up to the controller\'s rating of ${fmtNum(pol!.controllerPhaseMax!, 0)} A, for more pull.',
                  style: T.small,
                ),
              ]),
            ),
            Switch(
              value: b.limits.allowFullMotorCurrent,
              onChanged: pol?.controllerPhaseMax == null && !b.limits.allowFullMotorCurrent
                  ? null
                  : (on) async {
                      if (on) {
                        final ok = await confirm(context, title: 'Allow full motor current?', body: motorCurrentRisk, yes: 'Allow');
                        if (!ok) return;
                      }
                      app.updateBike((x) => x.limits = withLimits(motor: on));
                    },
            ),
          ]),
        ),
        const SectionLabel('Speed readout'),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(children: [
            _Row(
              'Wheel circumference',
              b.wheelCircumferenceM != null
                  ? '${fmtNum(b.wheelCircumferenceM!, 3)} m'
                  : (auto == null ? 'Not set' : '${fmtNum(auto.wheelCircumferenceM, 3)} m  (from controller)'),
              onTap: () async {
                final v = await _askNumber(context, 'Wheel circumference', b.wheelCircumferenceM, 'm',
                    'Roll the bike one full turn of the rear wheel and measure the distance. Leave empty to use the tyre size stored in the controller.');
                if (v != null) app.updateBike((x) => x.wheelCircumferenceM = v.value);
              },
            ),
            _Row(
              'Motor turns per wheel turn',
              b.reduction != null ? fmtNum(b.reduction!, 2) : (auto == null ? 'Not set' : '${fmtNum(auto.reduction, 2)}  (from controller)'),
              onTap: () async {
                final v = await _askNumber(context, 'Motor turns per wheel turn', b.reduction, '',
                    'Rear sprocket teeth divided by front sprocket teeth, times any gearbox ratio. Leave empty to use the value stored in the controller.');
                if (v != null) app.updateBike((x) => x.reduction = v.value);
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(children: [
                const Expanded(child: Text('Units', style: T.bodyDim)),
                SizedBox(
                  width: 150,
                  child: Segmented<bool>(values: const [false, true], labels: const ['km/h', 'mph'], selected: app.settings.mph, onChanged: app.setMph, height: 34),
                ),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Text('If the speed shown does not match a GPS reading, correct the two numbers above.', style: T.small.copyWith(color: C.faint)),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.k, this.v, {this.onTap, this.last = false});
  final String k;
  final String v;
  final VoidCallback? onTap;
  final bool last;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13),
          decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
          child: Row(children: [
            Expanded(child: Text(k, style: T.bodyDim)),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(v, style: T.body, textAlign: TextAlign.right),
            ),
            if (onTap != null) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.chevron_right, size: 18, color: C.faint)),
          ]),
        ),
      );
}

/// Null means cancelled; a result with a null value means "clear it".
Future<({double? value})?> _askNumber(BuildContext context, String title, double? initial, String unit, String help) {
  final c = TextEditingController(text: initial == null ? '' : (initial == initial.roundToDouble() ? initial.round().toString() : initial.toString()));
  ({double? value})? parse() {
    final t = c.text.trim().replaceAll(',', '.');
    if (t.isEmpty) return (value: null);
    final v = double.tryParse(t);
    return v == null || v <= 0 ? null : (value: v);
  }

  return showDialog<({double? value})>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(help),
        const SizedBox(height: 14),
        TextField(
          controller: c,
          autofocus: true,
          style: T.body,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
          decoration: InputDecoration(suffixText: unit, hintText: 'Not set'),
        ),
      ]),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        Btn.quiet('Cancel', dense: true, onPressed: () => Navigator.pop(context)),
        Btn.primary('Save', dense: true, onPressed: () => Navigator.pop(context, parse())),
      ],
    ),
  );
}
