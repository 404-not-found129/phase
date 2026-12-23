/// How status-frame ids map onto the controller's 16-bit word memory.
library;

/// Start address carried by each status frame id (0..54). Every frame holds
/// six consecutive words. The three telemetry blocks repeat every seven
/// frames; the rest are parameter blocks that come round about once a second.
const List<int> flashReadAddr = [
  0xE2, 0xE8, 0xEE, 0x00, 0x06, 0x0C, 0x12, //
  0xE2, 0xE8, 0xEE, 0x18, 0x1E, 0x24, 0x2A, //
  0xE2, 0xE8, 0xEE, 0x30, 0x5D, 0x63, 0x69, //
  0xE2, 0xE8, 0xEE, 0x7C, 0x82, 0x88, 0x8E, //
  0xE2, 0xE8, 0xEE, 0x94, 0x9A, 0xA0, 0xA6, //
  0xE2, 0xE8, 0xEE, 0xAC, 0xB2, 0xB8, 0xBE, //
  0xE2, 0xE8, 0xEE, 0xC4, 0xCA, 0xD0, //
  0xE2, 0xE8, 0xEE, 0xD6, 0xDC, 0xF4, 0xFA,
];

const Set<int> telemetryBlocks = {0xE2, 0xE8, 0xEE};

/// The 31 non-telemetry blocks, in address order.
final List<int> parameterBlocks = () {
  final s = flashReadAddr.toSet()..removeAll(telemetryBlocks);
  return (s.toList()..sort());
}();

/// Blocks stored in the first section of the vendor's `.heb` settings file.
final List<int> hebBlocks =
    parameterBlocks.where((a) => a <= 0xD0 && a != 0x5D).toList(growable: false);

/// The 156 word addresses of the `.heb` first section, in file order.
final List<int> hebAddrs = [
  for (final b in hebBlocks)
    for (var k = 0; k < 6; k++) b + k,
];

/// Frame ids that carry the second settings section (192 words).
const int secondSectionFirstId = 56;
const int secondSectionLastId = 87;
const int secondSectionWords = 192;

/// Start address of the block that holds [addr], or null if no frame carries it.
int? blockOf(int addr) {
  for (final b in parameterBlocks) {
    if (addr >= b && addr < b + 6) return b;
  }
  for (final b in telemetryBlocks) {
    if (addr >= b && addr < b + 6) return b;
  }
  return null;
}
