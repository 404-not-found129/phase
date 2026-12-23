/// The parameter catalogue: what each word of controller memory means, how it
/// is scaled, and whether this app is willing to change it.
///
/// Addresses, bit positions and scales follow two MIT-licensed community
/// projects (see THIRD_PARTY_NOTICES.md); wording is ours. Only fields that
/// have been written and read back on real hardware by one of those projects
/// carry an [Edit]; everything else is shown read-only with a reason.
library;

enum FieldKind {
  setting,
  calibration,
  counter,
  stamp,
  identity,
  live,
  command,
  binding,
  unknown,
}

/// How much care an editable field needs.
enum Tier {
  /// Changes how the bike feels, not what it can do.
  comfort,

  /// Changes how the bike pulls, brakes or reports charge.
  ride,

  /// Currents and the power curve. Can damage hardware if pushed.
  power,
}

enum Group {
  throttle('Throttle'),
  modes('Speed modes'),
  current('Current'),
  curve('Power curve'),
  regen('Regen braking'),
  boost('Boost'),
  battery('Battery gauge'),
  protection('Protection'),
  motor('Motor setup'),
  control('Control loop'),
  wiring('Inputs, outputs and display'),
  calibration('Factory calibration'),
  identity('Identity'),
  counters('Counters'),
  other('Unidentified');

  const Group(this.title);
  final String title;
}

/// Why a field cannot be edited here.
enum Lock {
  protection('Protection limit. A wrong value can let the battery, motor or controller be damaged.'),
  wiring('Describes how the bike is wired. A wrong value can stop the bike running or defeat an interlock.'),
  motor('Describes the motor. It is set when the controller learns the motor and must match it.'),
  control('Control-loop gain. FarDriver warns that wrong values can burn the controller.'),
  calibration('Measured at the factory or during self-learning.'),
  managed('Maintained by the controller itself.'),
  identity('Identifies the controller.'),
  command('Command register. Writing it triggers actions such as factory reset.'),
  binding('PIN and owner binding store.'),
  unverified('Nobody has confirmed what a write here does, so it stays read-only.');

  const Lock(this.reason);
  final String reason;
}

class Option {
  const Option(this.raw, this.label, {this.selectable = true});
  final int raw;
  final String label;

  /// False for values the controller may already hold but the app will not set.
  final bool selectable;
}

/// Limits that hold on every controller, in display units. Limits that depend
/// on the particular controller or bike come from `Policy`.
class Edit {
  const Edit(
    this.tier, {
    this.min,
    this.max,
    this.step = 1,
    this.options,
    this.help = '',
    this.requiresNonZero = false,
  });

  final Tier tier;
  final double? min;
  final double? max;
  final double step;
  final List<Option>? options;
  final String help;

  /// The vendor app refuses to write this field while it reads zero.
  final bool requiresNonZero;
}

class Field {
  Field(
    this.addr,
    this.name,
    this.kind, {
    String id = '',
    this.lo = 0,
    this.bits = 16,
    this.scale = 1,
    this.offset = 0,
    this.unit = '',
    this.signed = false,
    this.group = Group.other,
    this.edit,
    Lock? lock,
  })  : id = id.isNotEmpty ? id : 'w${addr.toRadixString(16).padLeft(2, '0')}_$lo',
        lock = edit != null ? null : (lock ?? _defaultLock(kind));

  final int addr;
  final String id;
  final String name;
  final FieldKind kind;
  final int lo;
  final int bits;
  final double scale;
  final double offset;
  final String unit;
  final bool signed;
  final Group group;
  final Edit? edit;
  final Lock? lock;

  bool get editable => edit != null;
  int get mask => ((1 << bits) - 1) << lo;

  /// True when two back-to-back reads may legitimately differ.
  bool get volatile => kind == FieldKind.live || kind == FieldKind.counter;

  int raw(int word) {
    var v = (word >> lo) & ((1 << bits) - 1);
    if (signed && (v & (1 << (bits - 1))) != 0) v -= 1 << bits;
    return v;
  }

  double value(int word) => raw(word) * scale + offset;

  int encode(double display) => ((display - offset) / scale).round();

  double decode(int rawValue) => rawValue * scale + offset;

  /// [word] with this field replaced by [rawValue]; other bits untouched.
  int merge(int word, int rawValue) =>
      (word & ~mask & 0xFFFF) | ((rawValue & ((1 << bits) - 1)) << lo);

  String format(int word) => formatRaw(raw(word));

  String formatRaw(int rawValue) {
    final opt = edit?.options?.where((o) => o.raw == rawValue).firstOrNull;
    if (opt != null) return opt.label;
    final v = decode(rawValue);
    final text = _number(v, scale);
    return unit.isEmpty ? text : '$text $unit';
  }

  static String _number(double v, double scale) {
    if (scale >= 1 || scale == _pct128) return v.round().toString();
    var t = v.toStringAsFixed(3);
    t = t.replaceFirst(RegExp(r'0+$'), '');
    return t.endsWith('.') ? t.substring(0, t.length - 1) : t;
  }

  static Lock _defaultLock(FieldKind k) => switch (k) {
        FieldKind.setting || FieldKind.unknown => Lock.unverified,
        FieldKind.calibration => Lock.calibration,
        FieldKind.counter || FieldKind.stamp || FieldKind.live => Lock.managed,
        FieldKind.identity => Lock.identity,
        FieldKind.command => Lock.command,
        FieldKind.binding => Lock.binding,
      };
}

const double _pct128 = 100 / 128;

/// RPM of each editable curve point (500..9000).
final List<int> curveRpms = [for (var r = 500; r <= 9000; r += 500) r];

String powerCurveId(int rpm) => 'power_$rpm';
String regenCurveId(int rpm) => 'regen_$rpm';

final List<Field> fields = _build();

final Map<String, Field> fieldById = {for (final f in fields) f.id: f};

final Map<int, List<Field>> fieldsByAddr = () {
  final m = <int, List<Field>>{};
  for (final f in fields) {
    m.putIfAbsent(f.addr, () => []).add(f);
  }
  return m;
}();

/// Addresses whose value may change between two reads with nothing written.
final Set<int> volatileAddrs = {
  for (final e in fieldsByAddr.entries)
    if (e.value.any((f) => f.volatile)) e.key,
};

Field field(String id) => fieldById[id] ?? (throw ArgumentError('no field "$id"'));

List<Field> _build() {
  final out = <Field>[];
  const s = FieldKind.setting;
  const cal = FieldKind.calibration;
  const live = FieldKind.live;
  const ident = FieldKind.identity;
  const cnt = FieldKind.counter;
  const unk = FieldKind.unknown;

  Field w(int a, String name, FieldKind k, Group g,
      {String id = '', double scale = 1, String unit = '', bool signed = false, double offset = 0, Edit? edit, Lock? lock}) {
    final f = Field(a, name, k,
        id: id, scale: scale, unit: unit, signed: signed, offset: offset, group: g, edit: edit, lock: lock);
    out.add(f);
    return f;
  }

  Field b(int a, int lo, int bits, String name, FieldKind k, Group g,
      {String id = '', double scale = 1, String unit = '', bool signed = false, double offset = 0, Edit? edit, Lock? lock}) {
    final f = Field(a, name, k,
        id: id, lo: lo, bits: bits, scale: scale, unit: unit, signed: signed, offset: offset, group: g, edit: edit, lock: lock);
    out.add(f);
    return f;
  }

  Field lo(int a, String name, FieldKind k, Group g,
          {String id = '', double scale = 1, String unit = '', bool signed = false, double offset = 0, Edit? edit, Lock? lock}) =>
      b(a, 0, 8, name, k, g, id: id, scale: scale, unit: unit, signed: signed, offset: offset, edit: edit, lock: lock);

  Field hi(int a, String name, FieldKind k, Group g,
          {String id = '', double scale = 1, String unit = '', bool signed = false, double offset = 0, Edit? edit, Lock? lock}) =>
      b(a, 8, 8, name, k, g, id: id, scale: scale, unit: unit, signed: signed, offset: offset, edit: edit, lock: lock);

  // 0x00 sensing calibration
  w(0x00, 'Battery voltage sense factor', cal, Group.calibration);
  w(0x01, 'Second voltage sense factor', cal, Group.calibration, signed: true);
  w(0x02, 'Phase A current sense factor', cal, Group.calibration);
  w(0x03, 'Battery current sense factor', cal, Group.calibration);
  w(0x04, 'Phase C current sense factor', cal, Group.calibration);
  w(0x05, 'Times settings were saved', cnt, Group.counters, id: 'save_count');

  // 0x06
  b(0x06, 0, 1, 'Config bit 0 (word 06)', unk, Group.other);
  b(0x06, 1, 2, 'Anti-theft pulse type', s, Group.wiring, lock: Lock.wiring);
  b(0x06, 3, 1, 'Config bit 3 (word 06)', unk, Group.other);
  b(0x06, 4, 4, 'RS485 protocol', s, Group.wiring, lock: Lock.wiring);
  hi(0x06, 'Brake-lever code', s, Group.wiring, lock: Lock.wiring);
  lo(0x07, 'Speed loop KI', s, Group.control, lock: Lock.control);
  hi(0x07, 'Speed loop KP', s, Group.control, lock: Lock.control);
  lo(0x08, 'Throttle closed voltage', s, Group.throttle, id: 'throttle_low', scale: 1 / 20, unit: 'V', lock: Lock.protection);
  hi(0x08, 'Throttle full voltage', s, Group.throttle, id: 'throttle_high', scale: 1 / 20, unit: 'V', lock: Lock.protection);
  w(0x09, 'Feature flags', s, Group.motor, lock: Lock.motor);
  w(0x0A, 'Ramp update interval', s, Group.throttle,
      id: 'ramp_interval',
      scale: 2,
      offset: 2,
      unit: 'ms',
      edit: const Edit(Tier.comfort,
          min: 10,
          max: 2002,
          step: 2,
          help: 'How often the throttle ramp moves one step. Longer intervals stretch the ramp and soften response.'));
  b(0x0B, 0, 4, 'Brake input mode', s, Group.wiring, lock: Lock.wiring);
  b(0x0B, 4, 3, 'Motor temperature sensor type', s, Group.motor, id: 'temp_sensor', lock: Lock.motor);
  b(0x0B, 7, 1, 'Phase wires swapped', s, Group.motor, lock: Lock.motor);
  b(0x0B, 8, 3, 'Slow-down strength', s, Group.wiring, lock: Lock.unverified);
  b(0x0B, 11, 1, 'Race response', s, Group.wiring, lock: Lock.unverified);
  b(0x0B, 12, 1, 'Anti-theft locks motor', s, Group.wiring, lock: Lock.wiring);
  b(0x0B, 13, 2, 'Park mode', s, Group.wiring, lock: Lock.wiring);
  b(0x0B, 15, 1, 'Motor direction reversed', s, Group.motor, lock: Lock.motor);

  // 0x0C
  w(0x0C, 'Learned phase offset', cal, Group.motor, scale: 0.1, unit: '°');
  w(0x0D, 'Empty-battery point', s, Group.battery,
      id: 'battery_empty',
      edit: const Edit(Tier.ride,
          min: 768, max: 1024, step: 4, help: 'Trims the gauge so it reads 0% when the pack is actually empty.'));
  w(0x0E, 'Full-battery point', s, Group.battery,
      id: 'battery_full',
      edit: const Edit(Tier.ride,
          min: 1024, max: 1536, step: 4, help: 'Trims the gauge so it reads 100% straight off the charger.'));
  lo(0x0F, 'Current loop start KI', s, Group.control, lock: Lock.control);
  hi(0x0F, 'Current loop mid KI', s, Group.control, lock: Lock.control);
  lo(0x10, 'Current loop max KI', s, Group.control, lock: Lock.control);
  hi(0x10, 'Current loop start KP', s, Group.control, lock: Lock.control);
  lo(0x11, 'Current loop mid KP', s, Group.control, lock: Lock.control);
  hi(0x11, 'Current loop max KP', s, Group.control, lock: Lock.control);

  // 0x12 motor
  w(0x12, 'Motor inductance Ld', cal, Group.motor);
  w(0x13, 'Alarm delay', s, Group.wiring, lock: Lock.unverified);
  lo(0x14, 'Motor pole pairs', s, Group.motor, id: 'pole_pairs', lock: Lock.motor);
  hi(0x14, 'Word 14 high byte', unk, Group.other);
  w(0x15, 'Mode 3 top speed', s, Group.modes,
      id: 'high_speed',
      unit: 'RPM',
      edit: const Edit(Tier.ride, step: 100, help: 'Motor speed limit in the fastest mode.'));
  w(0x16, 'Motor rated power', s, Group.motor, id: 'rated_power', unit: 'W', lock: Lock.motor);
  w(0x17, 'Rated battery voltage', s, Group.protection, id: 'rated_voltage', scale: 0.1, unit: 'V', lock: Lock.protection);

  // 0x18
  w(0x18, 'Motor rated speed', s, Group.motor, id: 'rated_speed', unit: 'RPM', lock: Lock.motor);
  w(0x19, 'Battery current limit', s, Group.current,
      id: 'line_current',
      scale: 0.25,
      unit: 'A',
      edit: const Edit(Tier.power,
          step: 1,
          help: 'Most current the controller draws from the battery. Sets peak power: watts are roughly pack voltage times this.'));
  b(0x1A, 0, 2, 'Regen trigger', s, Group.regen,
      id: 'regen_mode',
      edit: const Edit(Tier.ride,
          options: [
            Option(0, 'Follow', selectable: false),
            Option(1, 'Off'),
            Option(2, 'On brake lever'),
            Option(3, 'On throttle release', selectable: false),
          ],
          help: 'When the motor is used as a brake. Throttle-release regen is left out on purpose: on loose ground it can slide the rear wheel.'));
  b(0x1A, 2, 2, 'Throttle character', s, Group.throttle,
      id: 'throttle_profile',
      edit: const Edit(Tier.comfort,
          options: [Option(0, 'Linear'), Option(1, 'Sport'), Option(2, 'Eco')],
          help: 'Overall shape of the throttle. Linear follows your hand, Sport front-loads it, Eco holds back.'));
  b(0x1A, 4, 2, 'Field-weakening mode', s, Group.curve, lock: Lock.unverified);
  b(0x1A, 6, 2, 'Serial pin mode', s, Group.wiring, lock: Lock.wiring);
  b(0x1A, 8, 5, 'Speed pulses per revolution', s, Group.wiring, lock: Lock.wiring);
  b(0x1A, 13, 3, 'Gear switch mode', s, Group.wiring, lock: Lock.wiring);
  w(0x1B, 'Motor inductance Lq', cal, Group.motor);
  w(0x1C, 'Battery capacity', s, Group.battery,
      id: 'battery_capacity',
      unit: 'Ah',
      edit: const Edit(Tier.ride,
          min: 20, max: 250, step: 1, help: 'Used only for the charge gauge. Set it to the amp-hours printed on the pack.'));
  w(0x1D, 'Battery internal resistance code', s, Group.battery, lock: Lock.control);

  // 0x1E
  w(0x1E, 'Forward/reverse speed ratio', s, Group.modes, lock: Lock.unverified);
  w(0x1F, 'Low-voltage cutoff', s, Group.protection, id: 'low_voltage', scale: 0.1, unit: 'V', lock: Lock.protection);
  lo(0x20, 'Custom code, first character', ident, Group.identity, id: 'custom0');
  hi(0x20, 'Custom code, second character', ident, Group.identity, id: 'custom1');
  w(0x21, 'Interlock and relay flags', s, Group.wiring, lock: Lock.wiring);
  lo(0x22, 'Last save: year', FieldKind.stamp, Group.counters, id: 'stamp_year', offset: 2000);
  hi(0x22, 'Last save: month', FieldKind.stamp, Group.counters, id: 'stamp_month');
  lo(0x23, 'Last save: day', FieldKind.stamp, Group.counters, id: 'stamp_day');
  hi(0x23, 'Last save: hour', FieldKind.stamp, Group.counters, id: 'stamp_hour');

  // 0x24
  lo(0x24, 'Last save: minute', FieldKind.stamp, Group.counters, id: 'stamp_minute');
  hi(0x24, 'Last save: second', FieldKind.stamp, Group.counters, id: 'stamp_second');
  w(0x25, 'Over-voltage cutoff', s, Group.protection, id: 'high_voltage', scale: 0.1, unit: 'V', lock: Lock.protection);
  w(0x26, 'Boost battery current', s, Group.boost,
      id: 'boost_line',
      scale: 0.25,
      unit: 'A',
      edit: const Edit(Tier.power, step: 1, help: 'Battery current while boost is active. Never below the normal limit.'));
  w(0x27, 'Boost motor current', s, Group.boost,
      id: 'boost_phase',
      scale: 0.25,
      unit: 'A',
      edit: const Edit(Tier.power, step: 1, help: 'Motor current while boost is active. Never below the normal limit.'));
  w(0x28, 'Mode 1 top speed', s, Group.modes,
      id: 'low_speed', unit: 'RPM', edit: const Edit(Tier.ride, step: 100, help: 'Motor speed limit in the slowest mode.'));
  w(0x29, 'Reverse top speed', s, Group.modes, id: 'reverse_speed', unit: 'RPM', lock: Lock.unverified);

  // 0x2A
  w(0x2A, 'Mode 2 top speed', s, Group.modes,
      id: 'mid_speed', unit: 'RPM', edit: const Edit(Tier.ride, step: 100, help: 'Motor speed limit in the middle mode.'));
  w(0x2B, 'Throttle roll-off', s, Group.throttle,
      id: 'throttle_decel',
      edit: const Edit(Tier.comfort,
          min: 4, max: 224, step: 4, help: 'How quickly power drops when you close the throttle. Higher settles faster.'));
  lo(0x2C, 'Throttle release response', s, Group.throttle,
      id: 'throttle_release',
      edit: const Edit(Tier.comfort,
          min: 0,
          max: 192,
          step: 4,
          help: 'Behaviour at the moment the throttle closes. FarDriver does not document it; change it in small steps.'));
  hi(0x2C, 'Word 2C high byte', unk, Group.other);
  w(0x2D, 'Motor current limit', s, Group.current,
      id: 'phase_current',
      scale: 0.25,
      unit: 'A',
      edit: const Edit(Tier.power,
          step: 2, help: 'Most current sent to the motor. Sets pulling force from a standstill up to rated speed.'));
  w(0x2E, 'Analogue speedometer factor', s, Group.wiring, lock: Lock.wiring);
  w(0x2F, 'Throttle pickup', s, Group.throttle,
      id: 'throttle_accel',
      edit: const Edit(Tier.comfort,
          min: 2,
          max: 224,
          step: 4,
          help: 'How quickly power builds when you open the throttle. Higher is sharper. FarDriver suggests about 32 for a calm bike and 64 to 128 for a quick one.'));

  // 0x30
  w(0x30, 'Regen current', s, Group.regen,
      id: 'regen_normal',
      unit: 'A',
      edit: const Edit(Tier.ride, min: 0, max: 10, step: 1, help: 'Charging current while regen is braking gently.'));
  w(0x31, 'Regen current, peak', s, Group.regen,
      id: 'regen_max',
      unit: 'A',
      edit: const Edit(Tier.ride,
          min: 0, max: 20, step: 1, help: 'Hard ceiling for regen. Keep it at or under the charge current printed on the pack.'));
  lo(0x32, 'Mode 1 battery current', s, Group.modes,
      id: 'low_line_ratio',
      scale: _pct128,
      unit: '%',
      edit: const Edit(Tier.ride, min: 10, max: 100, step: 5, help: 'Share of the battery current limit available in the slowest mode.'));
  hi(0x32, 'Mode 2 battery current', s, Group.modes,
      id: 'mid_line_ratio',
      scale: _pct128,
      unit: '%',
      edit: const Edit(Tier.ride, min: 10, max: 100, step: 5, help: 'Share of the battery current limit available in the middle mode.'));
  lo(0x33, 'Mode 1 motor current', s, Group.modes,
      id: 'low_phase_ratio',
      scale: _pct128,
      unit: '%',
      edit: const Edit(Tier.ride, min: 10, max: 100, step: 5, help: 'Share of the motor current limit available in the slowest mode.'));
  hi(0x33, 'Mode 2 motor current', s, Group.modes,
      id: 'mid_phase_ratio',
      scale: _pct128,
      unit: '%',
      edit: const Edit(Tier.ride, min: 10, max: 100, step: 5, help: 'Share of the motor current limit available in the middle mode.'));
  w(0x34, 'Stall protection time', s, Group.protection, lock: Lock.protection);
  w(0x35, 'Speed pulse calibration', s, Group.wiring, lock: Lock.wiring);

  // 0x5D fault history
  for (var i = 0; i < 12; i++) {
    b(0x5D + i ~/ 2, i.isEven ? 0 : 8, 8, 'Fault counter ${i + 1}', cnt, Group.counters);
  }

  // 0x63
  w(0x63, 'Hardware battery current rating', ident, Group.identity, id: 'hw_line_max', scale: 0.25, unit: 'A');
  w(0x64, 'Hardware motor current rating', ident, Group.identity, id: 'hw_phase_max', scale: 0.25, unit: 'A');
  lo(0x65, 'Application code', s, Group.motor, lock: Lock.motor);
  hi(0x65, 'Word 65 high byte', unk, Group.other);
  w(0x66, 'Temperature sense factor', cal, Group.calibration);
  w(0x67, 'Hardware voltage rating', ident, Group.identity, id: 'hw_voltage_max', scale: 0.1, unit: 'V');
  w(0x68, 'Hardware current code', ident, Group.identity);

  // 0x69 input pins
  const pinNames = [
    (0x69, 12, 'Boost input pin'),
    (0x69, 8, 'Cruise input pin'),
    (0x69, 4, 'Side-stand input pin'),
    (0x69, 0, 'Park input pin'),
    (0x6A, 12, 'Forward input pin'),
    (0x6A, 8, 'Reverse input pin'),
    (0x6A, 4, 'High-speed input pin'),
    (0x6A, 0, 'Low-speed input pin'),
    (0x6B, 12, 'Charge input pin'),
    (0x6B, 8, 'Anti-theft input pin'),
    (0x6B, 4, 'Seat input pin'),
    (0x6B, 0, 'Voltage-switch input pin'),
  ];
  for (final (a, l, n) in pinNames) {
    b(a, l, 4, n, s, Group.wiring, lock: Lock.wiring);
  }
  w(0x6C, 'Speed limiter', s, Group.modes,
      id: 'speed_limiter',
      unit: 'RPM',
      edit: const Edit(Tier.ride, step: 100, help: 'Absolute motor speed ceiling. The mode speeds sit under it.'));
  w(0x6D, 'Odometer, low word', cnt, Group.counters, id: 'odo_low');
  lo(0x6E, 'Parameter set', ident, Group.identity, id: 'param_set');
  hi(0x6E, 'Special code', ident, Group.identity, id: 'special_code');

  // 0x7C
  lo(0x7C, 'Feature byte 0', s, Group.curve, lock: Lock.unverified);
  hi(0x7C, 'Feature byte 1', s, Group.wiring, lock: Lock.wiring);
  w(0x7D, 'Running time, low word', cnt, Group.counters, id: 'time_low', unit: 'min');
  w(0x7E, 'Running time, high word', cnt, Group.counters, id: 'time_high');
  w(0x7F, 'Info checksum, low word', ident, Group.identity);
  w(0x80, 'Info checksum, high word', ident, Group.identity);
  w(0x81, 'Odometer, high word', cnt, Group.counters, id: 'odo_high');

  // 0x82
  w(0x82, 'Throttle voltage', live, Group.throttle, id: 'throttle_volts', scale: 0.01, unit: 'V');
  w(0x83, 'Over-voltage recovery', s, Group.protection, scale: 0.1, unit: 'V', lock: Lock.protection);
  lo(0x84, 'Motor temperature limit', s, Group.protection, id: 'motor_temp_limit', unit: '°C', lock: Lock.protection);
  hi(0x84, 'Motor temperature recovery', s, Group.protection, unit: '°C', lock: Lock.protection);
  lo(0x85, 'Controller temperature limit', s, Group.protection, id: 'mos_temp_limit', unit: '°C', lock: Lock.protection);
  hi(0x85, 'Controller temperature recovery', s, Group.protection, unit: '°C', lock: Lock.protection);
  b(0x86, 0, 6, 'CAN configuration', s, Group.wiring, lock: Lock.wiring);
  b(0x86, 6, 2, 'Word 86 bits 6-7', unk, Group.other);
  hi(0x86, 'Hardware generation', ident, Group.identity, id: 'hw_char');
  lo(0x87, 'Firmware series', ident, Group.identity, id: 'fw_char');
  hi(0x87, 'Firmware revision', ident, Group.identity, id: 'fw_rev');

  // 0x88 power curve: one byte per point, percent of the current limits.
  lo(0x88, 'Power at standstill', s, Group.curve, id: 'power_0', unit: '%', lock: Lock.unverified);
  for (var i = 0; i < 18; i++) {
    final rpm = 500 * (i + 1);
    b(0x88 + (1 + i) ~/ 2, (3 + i).isOdd ? 8 : 0, 8, 'Power at $rpm RPM', s, Group.curve,
        id: powerCurveId(rpm),
        unit: '%',
        edit: const Edit(Tier.power,
            min: 0,
            max: 100,
            step: 5,
            help: 'Share of full current allowed at this motor speed. Above rated speed this is what drives field weakening.'));
  }
  hi(0x91, 'Power above 9000 RPM', s, Group.curve, unit: '%', lock: Lock.unverified);

  // Regen curve: signed byte per point, stored negative.
  for (var i = 0; i < 20; i++) {
    final rpm = 500 * i;
    final editable = rpm >= 500 && rpm <= 9000;
    b(0x92 + i ~/ 2, i.isEven ? 0 : 8, 8, 'Regen at $rpm RPM', s, Group.regen,
        id: regenCurveId(rpm),
        unit: '%',
        signed: true,
        edit: editable
            ? const Edit(Tier.ride,
                min: -30, max: 0, step: 5, help: 'Braking strength at this motor speed. 0 is none; -30 is the strongest this app sets.')
            : null,
        lock: editable ? null : Lock.unverified);
  }

  // 0x9C
  b(0x9C, 0, 5, 'Motor type constant (AN)', cal, Group.motor, id: 'motor_an');
  b(0x9C, 5, 1, 'Relay output', s, Group.wiring, lock: Lock.wiring);
  b(0x9C, 6, 2, 'No-load mode', s, Group.wiring, lock: Lock.unverified);
  b(0x9C, 8, 6, 'Motor matching (LM)', cal, Group.motor);
  b(0x9C, 14, 2, 'Word 9C bits 14-15', unk, Group.other);
  w(0x9D, 'Initial voltage', cal, Group.calibration, signed: true);
  w(0x9E, 'Limp-mode current factor', s, Group.protection, lock: Lock.protection);
  lo(0x9F, 'Voltage selection ratio', s, Group.protection, lock: Lock.protection);
  hi(0x9F, 'Word 9F high byte', unk, Group.other);

  // 0xA0 command register and serial number
  lo(0xA0, 'Command marker', FieldKind.command, Group.identity);
  hi(0xA0, 'Last system command', FieldKind.command, Group.identity);
  for (var a = 0xA1; a <= 0xAA; a++) {
    w(a, 'Serial number, characters ${2 * (a - 0xA1) + 1}-${2 * (a - 0xA1) + 2}', ident, Group.identity);
  }
  w(0xAB, 'PIN entry register', live, Group.identity);
  for (var a = 0xAC; a <= 0xB1; a++) {
    w(a, 'Binding store ${a - 0xAC + 1}', FieldKind.binding, Group.identity);
  }
  w(0xB2, 'Word B2', unk, Group.other);
  w(0xB3, 'Word B3', unk, Group.other);
  for (var i = 0; i < 8; i++) {
    b(0xB4 + i ~/ 2, i.isEven ? 0 : 8, 8, 'Display protocol byte ${i + 1}', s, Group.wiring, lock: Lock.wiring);
  }
  w(0xB8, 'Display protocol field positions', s, Group.wiring, lock: Lock.wiring);
  w(0xB9, 'Settings checksum', ident, Group.identity, id: 'settings_checksum');
  lo(0xBA, 'Display pulse width', s, Group.wiring, lock: Lock.wiring);
  hi(0xBA, 'Display pulse period', s, Group.wiring, lock: Lock.wiring);
  w(0xBB, 'Display current factor', s, Group.wiring, lock: Lock.wiring);
  w(0xBC, 'Park and seat release timing', s, Group.wiring, lock: Lock.wiring);
  lo(0xBD, 'Low-charge limit, stage 1', s, Group.protection, lock: Lock.protection);
  hi(0xBD, 'Low-charge limit, stage 2', s, Group.protection, lock: Lock.protection);

  // 0xBE
  b(0xBE, 0, 8, 'Low-battery limiting method', s, Group.protection, lock: Lock.protection);
  b(0xBE, 8, 4, 'Current sensor type', s, Group.motor, lock: Lock.motor);
  b(0xBE, 12, 4, 'Eco pickup strength', s, Group.throttle,
      id: 'eco_accel',
      edit: const Edit(Tier.comfort,
          min: 1, max: 8, step: 1, requiresNonZero: true, help: 'How hard the bike pulls in the Eco throttle character.'));
  w(0xBF, 'Boost duration', s, Group.boost,
      id: 'boost_duration',
      scale: 1 / 500,
      unit: 's',
      edit: const Edit(Tier.ride, min: 0, step: 1, help: 'How long one press of boost lasts.'));
  w(0xC0, 'Boost cool-down', s, Group.boost,
      id: 'boost_release',
      scale: 1 / 500,
      unit: 's',
      edit: const Edit(Tier.ride, min: 10, max: 120, step: 5, help: 'Wait before boost can be used again.'));
  w(0xC1, 'Park time', s, Group.wiring, scale: 1 / 500, unit: 's', lock: Lock.wiring);
  w(0xC2, 'Reverse timing and sound flags', s, Group.wiring, lock: Lock.wiring);
  w(0xC3, 'Torque signal calibration', cal, Group.calibration);

  // 0xC4
  w(0xC4, 'Self-learn voltage, low', cal, Group.motor);
  w(0xC5, 'Self-learn voltage, high', cal, Group.motor);
  w(0xC6, 'Slow-down RPM', s, Group.wiring, lock: Lock.unverified);
  w(0xC7, 'Start current', s, Group.motor, lock: Lock.motor);
  w(0xC8, 'Throttle plug-in protection', s, Group.protection, lock: Lock.protection);
  lo(0xC9, 'Exit-follow speed', s, Group.wiring, unit: 'RPM', lock: Lock.unverified);
  hi(0xC9, 'Reverse current ratio', s, Group.modes, lock: Lock.unverified);

  // 0xCA
  lo(0xCA, 'Angle learn state', cal, Group.motor);
  b(0xCA, 8, 4, 'Speed-limit input pin', s, Group.wiring, lock: Lock.wiring);
  b(0xCA, 12, 4, 'Repair input pin', s, Group.wiring, lock: Lock.wiring);
  lo(0xCB, 'CAN detect timing', s, Group.wiring, lock: Lock.wiring);
  hi(0xCB, 'Mode switch type and flags', s, Group.wiring, lock: Lock.wiring);
  lo(0xCC, 'Learned throttle', cal, Group.calibration);
  hi(0xCC, 'Speed limit, minimum charge', s, Group.protection, lock: Lock.protection);
  lo(0xCD, 'Speed limit, start charge', s, Group.protection, lock: Lock.protection);
  hi(0xCD, 'Speed limit by charge', s, Group.protection, lock: Lock.protection);
  lo(0xCE, 'Speed limit, maximum factor', s, Group.protection, lock: Lock.protection);
  b(0xCE, 8, 4, 'Slow-down factor', s, Group.wiring, lock: Lock.unverified);
  b(0xCE, 12, 4, 'Battery type', s, Group.battery, lock: Lock.protection);
  w(0xCF, 'Reverse acceleration', s, Group.modes, lock: Lock.unverified);

  // 0xD0
  lo(0xD0, 'Display data byte 0', s, Group.wiring, lock: Lock.wiring);
  hi(0xD0, 'Display data byte 1', s, Group.wiring, lock: Lock.wiring);
  lo(0xD1, 'Position sensor type', s, Group.motor, lock: Lock.motor);
  hi(0xD1, 'Average consumption', live, Group.counters, scale: 4, unit: 'Wh/km');
  lo(0xD2, 'Tyre aspect ratio', s, Group.wiring, id: 'tyre_aspect', unit: '%', lock: Lock.unverified);
  hi(0xD2, 'Rim diameter', s, Group.wiring, id: 'rim_inches', unit: 'in', lock: Lock.unverified);
  lo(0xD3, 'Average speed', live, Group.counters, unit: 'km/h');
  hi(0xD3, 'Tyre width', s, Group.wiring, id: 'tyre_width', unit: 'mm', lock: Lock.unverified);
  w(0xD4, 'Final drive reduction', s, Group.wiring, id: 'reduction', scale: 0.001, lock: Lock.unverified);
  w(0xD5, 'Display protocol configuration', s, Group.wiring, lock: Lock.wiring);

  // 0xD6 runtime state
  w(0xD6, 'Word D6', live, Group.other);
  w(0xD7, 'State flags 1', live, Group.other, id: 'state1');
  w(0xD8, 'State flags 2', live, Group.other, id: 'state2');
  w(0xD9, 'State flags 3', live, Group.other);
  w(0xDA, 'State flags 4', live, Group.other);
  w(0xDB, 'Controller temperature', live, Group.other, id: 'mos_temp', unit: '°C', signed: true);
  for (var a = 0xDC; a <= 0xE1; a++) {
    w(a, 'Runtime word ${a.toRadixString(16).toUpperCase()}', live, Group.other);
  }

  // Telemetry blocks
  w(0xE2, 'Status flags', live, Group.other, id: 'status');
  w(0xE3, 'Fault bits', live, Group.other, id: 'faults');
  w(0xE4, 'Modulation', live, Group.other, id: 'modulation');
  w(0xE5, 'Motor speed', live, Group.other, id: 'rpm', unit: 'RPM', signed: true);
  w(0xE6, 'Runtime word E6', live, Group.other, signed: true);
  w(0xE7, 'Runtime word E7', live, Group.other, signed: true);
  w(0xE8, 'Battery voltage', live, Group.other, id: 'volts', scale: 0.1, unit: 'V');
  w(0xE9, 'Runtime word E9', live, Group.other);
  w(0xEA, 'Battery current', live, Group.other, id: 'amps', scale: 0.25, unit: 'A', signed: true);
  w(0xEB, 'Runtime word EB', live, Group.other);
  w(0xEC, 'Runtime word EC', live, Group.other);
  w(0xED, 'Throttle depth', live, Group.other, id: 'throttle_depth');
  for (var a = 0xEE; a <= 0xF3; a++) {
    w(a, 'Runtime word ${a.toRadixString(16).toUpperCase()}', live, Group.other);
  }

  // 0xF4 / 0xFA runtime
  w(0xF4, 'Motor temperature', live, Group.other, id: 'motor_temp', unit: '°C', signed: true);
  lo(0xF5, 'Runtime byte F5', live, Group.other);
  hi(0xF5, 'Battery charge', live, Group.other, id: 'soc', unit: '%');
  lo(0xF6, 'Runtime byte F6', live, Group.other);
  hi(0xF6, 'Last modified: year', live, Group.other, offset: 2000);
  lo(0xF7, 'Last modified: month', live, Group.other);
  hi(0xF7, 'Last modified: day', live, Group.other);
  w(0xF8, 'Control loop time, total', live, Group.other, scale: 0.125, unit: 'µs');
  w(0xF9, 'Control loop time, single', live, Group.other, scale: 0.125, unit: 'µs');
  w(0xFA, 'Phase A zero offset', live, Group.other);
  w(0xFB, 'Phase C zero offset', live, Group.other);
  w(0xFC, 'Motor stop state', live, Group.other);
  w(0xFD, 'Runtime word FD', live, Group.other);
  w(0xFE, 'Motor running state', live, Group.other);
  w(0xFF, 'Runtime word FF', live, Group.other);

  return List.unmodifiable(out);
}
