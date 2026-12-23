import 'package:fardriver/fardriver.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/preset_text.dart';
import '../theme.dart';
import '../widgets.dart';
import 'bike_settings.dart';

/// Loads [preset] into the draft. If the preset reaches for a limit the
/// rider has not lifted yet, asks first: each one carries its own risk, so
/// none is lifted without being put in front of them.
Future<void> choosePreset(BuildContext context, AppState app, Preset preset) async {
  final gates = app.gatesFor(preset);
  if (gates.speed || gates.motor || gates.battery) {
    final go = await showSheet<bool>(context, (context) => _Gates(app: app, preset: preset));
    if (go != true) return;
  }
  app.loadPreset(preset);
}

class _Gates extends StatefulWidget {
  const _Gates({required this.app, required this.preset});
  final AppState app;
  final Preset preset;

  @override
  State<_Gates> createState() => _GatesState();
}

class _GatesState extends State<_Gates> {
  late final gates = widget.app.gatesFor(widget.preset);
  bool _speed = false, _motor = false;
  final _battery = TextEditingController();

  @override
  void dispose() {
    _battery.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app, pol = app.policy!, limits = app.bike!.limits;
    final open = Policy(
      factory: pol.factory,
      nameplate: pol.nameplate,
      bike: limits.copyWith(allowAboveStockSpeed: true, allowFullMotorCurrent: true),
    );
    final name = presetText(widget.preset, oldTune: app.referenceIsOldTune).name;
    final amps = double.tryParse(_battery.text.trim().replaceAll(',', '.'));

    Widget gate({required String title, required String now, required String then, required String risk, required bool on, required ValueChanged<bool> set}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Panel(
            color: C.bg,
            border: on ? C.accent : C.line,
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(title, style: T.strong)),
                Switch(value: on, onChanged: set),
              ]),
              Text(on ? then : now, style: T.small.copyWith(color: C.text)),
              const SizedBox(height: 6),
              Padding(padding: const EdgeInsets.only(right: 8), child: Text(risk, style: T.small)),
            ]),
          ),
        );

    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('How far should $name go?', style: T.heading),
        const SizedBox(height: 6),
        Text('As this bike is set up, $name is held back. Each of these lifts one limit. Leave them off and it stays inside what the bike already does.',
            style: T.bodyDim),
        const SizedBox(height: 14),
        if (gates.motor)
          gate(
            title: 'Full motor current',
            now: 'Stays at ${fmtNum(pol.phaseCeiling, 0)} A.',
            then: 'Goes to ${fmtNum(open.phaseCeiling, 0)} A, the controller\'s rating.',
            risk: motorCurrentRisk,
            on: _motor,
            set: (v) => setState(() => _motor = v),
          ),
        if (gates.speed)
          gate(
            title: 'More top speed',
            now: 'Stays at ${fmtInt(pol.stockHighSpeed)} RPM.',
            then: 'Goes to ${fmtInt(open.highSpeedCeiling)} RPM${_kmh(app, open.highSpeedCeiling)}'
                '${widget.preset.raisesCurve ? ', with the power curve raised' : ''}.',
            risk: widget.preset.raisesCurve ? overclockRisk : moreSpeedRisk,
            on: _speed,
            set: (v) => setState(() => _speed = v),
          ),
        if (gates.battery)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Panel(
              color: C.bg,
              border: amps != null && amps > 0 ? C.accent : C.line,
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('More battery current', style: T.strong),
                const SizedBox(height: 4),
                Text(
                  'Stays at ${fmtNum(pol.stockLine, 0)} A unless you enter the current your battery\'s protection board allows continuously. '
                  'It is on the pack label or in its specification. Phase does not guess it: too much current is how packs overheat. '
                  'This controller tops out at ${fmtNum(pol.controllerLineMax, 0)} A.',
                  style: T.small,
                ),
                const SizedBox(height: 10),
                Row(children: [
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _battery,
                      style: T.body,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                      decoration: const InputDecoration(hintText: 'Rating'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text('A continuous', style: T.small),
                ]),
              ]),
            ),
          ),
        const SizedBox(height: 6),
        Btn.primary('Load $name', onPressed: () {
          app.updateBike((b) => b.limits = b.limits.copyWith(
                allowAboveStockSpeed: _speed ? true : null,
                allowFullMotorCurrent: _motor ? true : null,
                batteryContinuousA: amps != null && amps > 0 ? () => amps : null,
              ));
          Navigator.pop(context, true);
        }),
        const SizedBox(height: 8),
        Btn('Cancel', onPressed: () => Navigator.pop(context, false)),
      ]),
    );
  }

  static String _kmh(AppState app, double rpm) {
    final v = app.speedFor(rpm);
    return v == null ? '' : ', about ${v.round()} ${app.speedUnit}';
  }
}
