import 'dart:convert';
import 'dart:io';

import 'package:fardriver/fardriver.dart';
import 'package:test/test.dart';

List<int> h(String s) => [for (final p in s.split(' ')) int.parse(p, radix: 16)];

MemoryImage baseline() => MemoryImage.fromJson(
    jsonDecode(File('test/fixtures/baseline_snapshot.json').readAsStringSync()) as Map<String, dynamic>);

void main() {
  group('frames to the controller', () {
    test('match bytes seen from the vendor app', () {
      expect(Tx.open, h('AA 13 EC 07 5F 5F 6E 91'));
      expect(Tx.keepAlive, h('AA 13 EC 07 09 6F 28 D7'));
      expect(Tx.requestSecondSection, h('AA 13 EC 07 0A 38 F2 0D'));
      expect(Tx.command(0x13, 0x07, 0x01, 0x5F), h('AA 13 EC 07 01 5F 10 EF'));
      expect(Tx.saveToFlash, h('AA C6 A0 A0 88 04 C5 0C'));
      expect(Tx.writeWord(0x2F, 65), h('AA C6 2F 2F 41 00 89 A0'));
      expect(Tx.write(0xAB, [0x34, 0x14]), h('AA C6 AB AB 34 14 C7 E6'));
    });

    test('save stamp is a ten-byte write to 0x22', () {
      final f = Tx.saveStamp(DateTime(2026, 11, 21, 15, 9, 54));
      expect(f.sublist(0, 10), h('AA CA 22 22 1A 0B 15 0F 09 36'));
      expect(f.length, 12);
    });
  });

  group('a real capture', () {
    final rx = <List<int>>[];
    final tx = <String>[];
    for (final line in File('test/fixtures/capture_run5.txt').readAsLinesSync()) {
      final p = line.trim().split(RegExp(r'\s+'));
      if (p.length != 3) continue;
      if (p[1] == 'TX') tx.add(p[2]);
      if (p[1] == 'RX') {
        rx.add([for (var i = 0; i < p[2].length; i += 2) int.parse(p[2].substring(i, i + 2), radix: 16)]);
      }
    }

    test('decodes with no rejected frames and fills memory', () {
      final dec = FrameDecoder();
      final mem = ControllerMemory();
      final ids = <int>{};
      var filler = 0;
      for (final chunk in rx) {
        for (final e in dec.feed(chunk)) {
          if (e is IdleFiller) filler++;
          if (e is! StatusFrame) continue;
          ids.add(e.id);
          if (e.isSecondSection) {
            mem.putSecond(e.id, e.words);
          } else {
            mem.putBlock(e.address!, e.words);
          }
        }
      }
      expect(dec.goodFrames, 975);
      expect(dec.rejectedFrames, 0);
      expect(filler, greaterThan(0), reason: 'the capture starts before the greeting');
      expect(ids.where((i) => i < 55).length, 55);
      expect(ids.where((i) => i >= 56).length, 32);
      expect(mem.complete, isTrue);
      expect(mem.secondComplete, isTrue);

      final want = baseline();
      final got = mem.image();
      expect(got.second, want.second);
      for (final a in hebAddrs) {
        if (volatileAddrs.contains(a)) continue;
        expect(got[a], want[a], reason: 'word 0x${a.toRadixString(16)}');
      }
      expect(Identity.fromImage(got)!.firmwareKey, 'HA80');
    });

    test('contains the second-section request this app sends', () {
      expect(tx, contains('aa13ec070a38f20d'));
    });
  });

  group('settings file', () {
    test('export is byte-identical to the vendor layout', () {
      final heb = File('test/fixtures/baseline.heb').readAsBytesSync();
      expect(baseline().toHeb(), heb);
      final back = MemoryImage.fromHeb(heb);
      expect(back.toHeb(), heb);
      expect(back.valueOf('line_current'), 130);
    });
  });

  group('catalogue', () {
    test('ids are unique and bits never overlap', () {
      expect(fieldById.length, fields.length);
      for (final e in fieldsByAddr.entries) {
        var mask = 0;
        for (final f in e.value) {
          expect(mask & f.mask, 0, reason: '${f.name} overlaps at 0x${e.key.toRadixString(16)}');
          mask |= f.mask;
        }
      }
    });

    test('decodes a real controller sensibly', () {
      final b = baseline();
      expect(b.valueOf('line_current'), 130);
      expect(b.valueOf('phase_current'), 350);
      expect(b.valueOf('boost_phase'), 360);
      expect(b.valueOf('hw_line_max'), 150);
      expect(b.valueOf('rated_voltage'), closeTo(72.0, 1e-9));
      expect(b.valueOf('low_voltage'), closeTo(60.0, 1e-9));
      expect(b.rawOf('pole_pairs'), 4);
      expect(b.valueOf('high_speed'), 4200);
      expect(b.valueOf('speed_limiter'), 6000);
      expect(b.valueOf(powerCurveId(500)), 100);
      expect(b.valueOf(powerCurveId(5000)), 75);
      expect(b.valueOf(powerCurveId(5500)), 1);
      expect(b.valueOf(regenCurveId(500)), -10);
      expect(b.valueOf(regenCurveId(4500)), -20);
      expect(b.rawOf('throttle_profile'), 2);
      expect(b.rawOf('regen_mode'), 1);
      expect(b.valueOf('throttle_low'), closeTo(1.10, 1e-9));
      expect(b.valueOf('boost_duration'), 10);
      expect(b.valueOf('ramp_interval'), 100);
      expect(b.rawOf('eco_accel'), 8);
      expect(b.rawOf('motor_temp_limit'), 160);
      expect(b.rawOf('mos_temp_limit'), 100);
      final id = Identity.fromImage(b)!;
      expect(id.serial, 'JSWX2C2605232776AC28');
      expect(id.hwVolts, 72);
      expect(Identity.savedAt(b), isNotNull);
      final cal = SpeedCalibration.fromImage(b)!;
      expect(cal.reduction, 4);
      expect(cal.wheelCircumferenceM, closeTo(1.485, 0.01));
      expect(Policy.misreads(b, nameplate: const Nameplate(72, 150), liveVolts: 78), isEmpty);
      expect(Policy.oddSettings(b).map((o) => o.text), isEmpty);
    });

    test('merging a bit field leaves its neighbours alone', () {
      final f = field('throttle_profile');
      final w = baseline()[f.addr]!;
      final next = f.merge(w, 1);
      expect(f.raw(next), 1);
      expect(next & ~f.mask, w & ~f.mask);
    });
  });

  group('policy', () {
    final b = baseline();

    test('stock is the ceiling until a battery rating is known', () {
      final p = Policy(factory: b);
      expect(p.lineCeiling, 130);
      expect(p.rangeFor(field('line_current'))!.max, 130);
      expect(p.rangeFor(field('line_current'))!.min, 65);
      expect(p.lineCeilingReason, CeilingReason.stock);
    });

    test('battery rating and confirmed hardware rating raise it, lowest wins', () {
      final plate = Nameplate.parse('WC72V150AB_17_1ZHA80');
      expect(plate!.amps, 150);
      var p = Policy(factory: b, bike: const BikeLimits(batteryContinuousA: 200), nameplate: plate);
      expect(p.hardwareRatingConfirmed, isTrue);
      expect(p.lineCeiling, 150);
      expect(p.lineCeilingReason, CeilingReason.controller);
      p = Policy(factory: b, bike: const BikeLimits(batteryContinuousA: 140), nameplate: plate);
      expect(p.lineCeiling, 140);
      expect(p.lineCeilingReason, CeilingReason.battery);
      // Without a model name to cross-check, the stored rating is not trusted.
      p = Policy(factory: b, bike: const BikeLimits(batteryContinuousA: 200));
      expect(p.lineCeiling, 130);
    });

    test('speed stays at stock unless explicitly allowed, then bounded', () {
      expect(Policy(factory: b).highSpeedCeiling, 4200);
      final p = Policy(factory: b, bike: const BikeLimits(allowAboveStockSpeed: true));
      expect(p.highSpeedCeiling, 6000); // limiter is lower than 2x rated speed on this IPM motor
    });

    test('rejects combinations that break ordering rules', () {
      final p = Policy(factory: b, bike: const BikeLimits(batteryContinuousA: 300), nameplate: const Nameplate(72, 150));
      Map<int, int> withDraft(Map<String, double> d) => ChangeSet.fromDraft(
          b, {for (final e in d.entries) e.key: field(e.key).encode(e.value)}).applyTo(b.words);
      expect(p.violations(b.words, current: b), isEmpty);
      expect(p.violations(withDraft({'line_current': 140}), current: b), isNotEmpty, reason: 'boost left below max');
      expect(p.violations(withDraft({'line_current': 140, 'boost_line': 140}), current: b), isEmpty);
      expect(p.violations(withDraft({'line_current': 160, 'boost_line': 160}), current: b), isNotEmpty);
      expect(p.violations(withDraft({'low_speed': 3000}), current: b), isNotEmpty);
      expect(p.violations(withDraft({'regen_normal': 6}), current: b), isNotEmpty);
      expect(p.violations(withDraft({powerCurveId(3000): 95}), current: b), isNotEmpty);
      expect(p.violations(withDraft({powerCurveId(3000): 85}), current: b), isEmpty);
      expect(p.violations(withDraft({'phase_current': 400, 'boost_phase': 400}), current: b), isNotEmpty);
    });

    test('every preset resolves to an allowed change on a real controller', () {
      for (final bike in const [
        BikeLimits(),
        BikeLimits(batteryContinuousA: 145, batteryChargeA: 20, allowAboveStockSpeed: true),
        BikeLimits(batteryContinuousA: 500, allowAboveStockSpeed: true, allowFullMotorCurrent: true),
      ]) {
        final p = Policy(factory: b, bike: bike, nameplate: const Nameplate(72, 150));
        for (final preset in presets) {
          final r = resolvePreset(preset, p);
          final set = ChangeSet.fromDraft(b, r.draft);
          expect(p.violations(set.applyTo(b.words), current: b), isEmpty, reason: preset.id);
        }
      }
      final p = Policy(factory: b, bike: const BikeLimits(batteryContinuousA: 145), nameplate: const Nameplate(72, 150));
      final max = resolvePreset(presets.firstWhere((x) => x.id == 'max'), p);
      expect(field('line_current').decode(max.draft['line_current']!), 145);
      expect(field('boost_line').decode(max.draft['boost_line']!), 145);
      expect(field('phase_current').decode(max.draft['phase_current']!), 360);
      final learner = resolvePreset(presets.firstWhere((x) => x.id == 'learner'), p);
      expect(field('line_current').decode(learner.draft['line_current']!), 78);
      expect(field('high_speed').decode(learner.draft['high_speed']!), 2900);
    });

    test('torque, speed and max reach only as far as the rider has allowed', () {
      Preset pre(String id) => presets.firstWhere((x) => x.id == id);
      double got(ResolvedPreset r, String id) => field(id).decode(r.draft[id]!);
      const plate = Nameplate(72, 150);
      final stockSpeed = b.valueOf('high_speed')!, stockPhase = b.valueOf('phase_current')!;

      // Nothing allowed: torque may use the boost level, nothing more, and says why.
      final shut = Policy(factory: b, nameplate: plate);
      final t0 = resolvePreset(pre('torque'), shut);
      expect(got(t0, 'phase_current'), 360);
      expect(got(t0, 'line_current'), 130);
      expect(got(t0, 'high_speed'), stockSpeed);
      expect(t0.notes.join(' '), contains('no battery rating'));
      final s0 = resolvePreset(pre('speed'), shut);
      expect(got(s0, 'high_speed'), stockSpeed);
      expect(got(s0, 'phase_current'), stockPhase);
      expect(s0.notes.join(' '), contains('has not been allowed'));

      // Everything allowed: each goes to the hardware's own figure, never past it.
      final open = Policy(
          factory: b, nameplate: plate, bike: const BikeLimits(batteryContinuousA: 500, allowAboveStockSpeed: true, allowFullMotorCurrent: true));
      expect(open.controllerPhaseMax, b.valueOf('hw_phase_max'));
      final t1 = resolvePreset(pre('torque'), open);
      expect(got(t1, 'line_current'), 150, reason: 'the controller rating, not the 500 A battery');
      expect(got(t1, 'phase_current'), open.phaseCeiling);
      expect(got(t1, 'phase_current'), greaterThanOrEqualTo(360));
      expect(got(t1, 'high_speed'), stockSpeed, reason: 'torque leaves speed alone');
      final s1 = resolvePreset(pre('speed'), open);
      expect(got(s1, 'high_speed'), open.highSpeedCeiling);
      expect(got(s1, 'phase_current'), stockPhase, reason: 'speed leaves power alone');
      expect(got(s1, 'line_current'), 130);
      final m1 = resolvePreset(pre('max'), open);
      expect(got(m1, 'phase_current'), got(t1, 'phase_current'));
      expect(got(m1, 'high_speed'), got(s1, 'high_speed'));

      // A rating that cannot be cross-checked against the model name is not believed.
      final unnamed = Policy(factory: b, bike: const BikeLimits(allowFullMotorCurrent: true));
      expect(unnamed.controllerPhaseMax, isNull);
      expect(unnamed.phaseCeiling, 360);
    });

    test('the situation tunes do what their names say', () {
      const plate = Nameplate(72, 150);
      double got(String id, String f, BikeLimits bike) =>
          field(f).decode(resolvePreset(presets.firstWhere((x) => x.id == id), Policy(factory: b, bike: bike, nameplate: plate)).draft[f]!);
      double was(String f) => b.valueOf(f)!;
      const shut = BikeLimits();
      const open = BikeLimits(batteryContinuousA: 500, allowAboveStockSpeed: true, allowFullMotorCurrent: true);

      expect(presets.map((p) => p.id).toSet(), hasLength(presets.length));

      // Wheelie: pull in every mode, no extra battery draw or speed, linear throttle.
      expect(got('wheelie', 'phase_current', open), b.valueOf('hw_phase_max'));
      expect(got('wheelie', 'line_current', open), was('line_current'));
      expect(got('wheelie', 'high_speed', open), was('high_speed'));
      expect(got('wheelie', 'low_phase_ratio', open), 100);
      expect(got('wheelie', 'throttle_profile', open), 0);

      // Overclock without permission changes no curve point; with it, every
      // reachable point rises and the curve still never climbs with speed.
      final lim = was('speed_limiter');
      double last = 100;
      for (final rpm in curveRpms.where((r) => r < lim)) {
        final id = powerCurveId(rpm);
        expect(got('overclock', id, shut), was(id));
        final v = got('overclock', id, open);
        expect(v, greaterThanOrEqualTo(was(id)));
        expect(v, lessThanOrEqualTo(100));
        expect(v, lessThanOrEqualTo(last));
        last = v;
      }
      expect(curveRpms.where((r) => r < lim && got('overclock', powerCurveId(r), open) > was(powerCurveId(r))), isNotEmpty);
      expect(got('overclock', 'line_current', open), 150);

      // The calm ones never exceed the reference, whatever is allowed.
      for (final id in ['three', 'wet', 'range', 'home', 'half', 'yard', 'pit', 'enduro', 'mx']) {
        for (final f in ['line_current', 'phase_current', 'boost_line', 'boost_phase', 'high_speed', 'mid_speed', 'low_speed']) {
          if (id == 'three' && (f == 'mid_speed' || f == 'low_speed')) continue; // a share of mode 3 instead
          expect(got(id, f, open), lessThanOrEqualTo(was(f)), reason: '$id $f');
        }
      }
      expect(got('three', 'low_speed', shut), lessThan(got('three', 'mid_speed', shut)));
      expect(got('three', 'mid_speed', shut), lessThan(got('three', 'high_speed', shut)));
    });

    test('overclock steps climb, stay in bounds and touch only power', () {
      const plate = Nameplate(72, 150);
      const all = [
        BikeLimits(),
        BikeLimits(allowFullMotorCurrent: true),
        BikeLimits(allowAboveStockSpeed: true),
        BikeLimits(batteryContinuousA: 1),
        BikeLimits(batteryContinuousA: 500, allowAboveStockSpeed: true, allowFullMotorCurrent: true),
      ];
      for (final bike in all) {
        final pol = Policy(factory: b, bike: bike, nameplate: plate);
        final oc = Overclock(pol);
        Map<String, int>? last;
        for (final l in OverclockLevel.values) {
          final s = oc.level(l);
          expect(s.keys.toSet().difference(Overclock.fieldIds), isEmpty);
          final words = ChangeSet.fromDraft(b, s).applyTo(b.words);
          expect(pol.violations(words, current: b), isEmpty, reason: '${bike.toJson()} $l');
          for (final e in s.entries) {
            final v = field(e.key).decode(e.value);
            expect(v, greaterThanOrEqualTo(b.valueOf(e.key)!), reason: '$l ${e.key}');
            if (last != null) expect(v, greaterThanOrEqualTo(field(e.key).decode(last[e.key]!)), reason: '$l ${e.key}');
          }
          last = s;
        }
        // Where there is any room at all, the small step already uses some.
        final small = oc.level(OverclockLevel.small);
        for (final p in const [OverclockPart.battery, OverclockPart.motor, OverclockPart.speed]) {
          final id = Overclock.idOf(p)!;
          expect(field(id).decode(small[id]!) > b.valueOf(id)!, oc.hasRoom(p), reason: '${bike.toJson()} $p');
        }
        // Without a battery rating that allows it, battery current never moves.
        if ((bike.batteryContinuousA ?? 0) < 100) expect(last!['line_current'], b.rawOf('line_current'));
        // Without the go-ahead for speed, neither speed nor the curve does.
        if (!bike.allowAboveStockSpeed) {
          for (final id in ['high_speed', for (final r in curveRpms) powerCurveId(r)]) {
            if (last!.containsKey(id)) expect(last[id], b.rawOf(id), reason: id);
          }
        }
        expect(ChangeSet.fromDraft(b, oc.level(OverclockLevel.none)).isEmpty, isTrue);
      }
      final open = Overclock(Policy(factory: b, bike: all.last, nameplate: plate));
      final full = open.level(OverclockLevel.big);
      expect(field('line_current').decode(full['line_current']!), 150);
      expect(field('phase_current').decode(full['phase_current']!), b.valueOf('hw_phase_max'));
      // Asking for more than the ceiling by hand gets the ceiling.
      expect(open.at(OverclockPart.motor, 5000)['phase_current'], full['phase_current']);
      expect(open.levelOf(MemoryImage(ChangeSet.fromDraft(b, full).applyTo(b.words))), OverclockLevel.big);
    });

    test('an unusual tune is left alone, a wrong memory map is caught', () {
      Map<int, int> withValues(Map<String, double> v) {
        final w = Map.of(b.words);
        for (final e in v.entries) {
          final f = field(e.key);
          w[f.addr] = f.merge(w[f.addr]!, f.encode(e.value));
        }
        return w;
      }

      // Values another app may well have set, beyond what this app offers.
      final tuned = MemoryImage(withValues({'regen_normal': 18, 'regen_max': 40, 'boost_release': 0, 'battery_capacity': 12}));
      expect(Policy.misreads(tuned, nameplate: const Nameplate(72, 150), liveVolts: 80), isEmpty);
      final odd = Policy.oddSettings(tuned).map((o) => o.field.id).toSet();
      expect(odd, {'regen_normal', 'regen_max', 'boost_release', 'battery_capacity'});
      final p = Policy(factory: tuned, nameplate: const Nameplate(72, 150));
      expect(p.rangeFor(field('regen_normal')), isNull);
      expect(p.whyUnavailable(field('regen_normal'), tuned), contains('left exactly as it is'));
      expect(p.rangeFor(field('line_current')), isNotNull, reason: 'the rest stays tunable');
      for (final preset in presets) {
        final r = resolvePreset(preset, p);
        final set = ChangeSet.fromDraft(tuned, r.draft);
        expect(set.changes.where((c) => odd.contains(c.field.id)), isEmpty, reason: '${preset.id} must not touch them');
        expect(p.violations(set.applyTo(tuned.words), current: tuned), isEmpty, reason: preset.id);
      }

      // The same memory read through the wrong map comes out wild.
      expect(Policy.misreads(MemoryImage(withValues({'rated_voltage': 300}))), isNotEmpty);
      expect(Policy.misreads(MemoryImage(withValues({'line_current': 2}))), isNotEmpty);
      expect(Policy.misreads(MemoryImage(withValues({'phase_current': 40}))), isNotEmpty, reason: 'far below battery current');
      expect(Policy.misreads(MemoryImage(withValues({'pole_pairs': 0}))), isNotEmpty);
      expect(Policy.misreads(b, liveVolts: 24).single, contains('battery measures'));
      expect(Policy.misreads(b, nameplate: const Nameplate(24, 150)).single, contains('named for 24 V'));
    });
  });
}
