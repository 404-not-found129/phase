import 'package:fardriver/fardriver.dart';

/// One sentence on why the battery-current ceiling sits where it does.
/// [ref] names the reference tune inside a sentence: "stock", or "the old
/// tune" on a bike that reached Phase already tuned.
String lineCeilingWhy(Policy pol, {String ref = 'stock'}) {
  final atRef = pol.lineCeiling <= pol.stockLine;
  return switch (pol.lineCeilingReason) {
    CeilingReason.stock => 'Capped at $ref until you enter your battery\'s rating in bike settings.',
    CeilingReason.battery => atRef ? 'Capped at $ref: your battery rating does not allow more.' : 'Capped by your battery rating.',
    CeilingReason.controller => atRef ? 'Capped at $ref: the controller is already at its rating.' : 'Capped by the controller\'s rating.',
    CeilingReason.factoryBoost => 'Capped at the level the bike already uses for boost.',
  };
}

String lineCeilingShort(Policy pol, {String name = 'Stock'}) => switch (pol.lineCeilingReason) {
      CeilingReason.stock => '$name value',
      CeilingReason.battery => 'Battery rating',
      CeilingReason.controller => 'Controller rating',
      CeilingReason.factoryBoost => 'Boost level',
    };
