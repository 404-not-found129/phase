/// Checksums used on the controller link.
///
/// Status frames and address writes carry CRC-16/MODBUS (reflected polynomial
/// 0xA001) seeded with 0x7F3C instead of 0xFFFF, low byte first on the wire.
/// The older 8-byte command frames carry a byte sum and its complement.
library;

const int crcSeed = 0x7F3C;

int crc16(List<int> data, {int start = 0, int? end, int seed = crcSeed}) {
  var crc = seed;
  final stop = end ?? data.length;
  for (var i = start; i < stop; i++) {
    crc ^= data[i] & 0xFF;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xA001 : crc >> 1;
    }
  }
  return crc & 0xFFFF;
}

/// Appends the two CRC bytes (low, high) to [body].
List<int> sealCrc16(List<int> body) {
  final c = crc16(body);
  return [...body, c & 0xFF, c >> 8];
}

int sum16(List<int> data, {int start = 0, int? end}) {
  var s = 0;
  final stop = end ?? data.length;
  for (var i = start; i < stop; i++) {
    s += data[i] & 0xFF;
  }
  return s & 0xFFFF;
}

final List<int> _crc32Table = List<int>.generate(256, (i) {
  var n = i;
  for (var k = 0; k < 8; k++) {
    n = (n & 1) != 0 ? (n >> 1) ^ 0xEDB88320 : n >> 1;
  }
  return n;
}, growable: false);

/// CRC-32 as used per 2 KB block in the vendor's firmware transfer. The block
/// index is folded in first, then the data.
int crc32Block(int index, List<int> data) {
  var crc = 0xFFFFFFFF;
  crc = _crc32Table[(crc ^ index) & 0xFF] ^ (crc >> 8);
  for (final b in data) {
    crc = _crc32Table[(crc ^ b) & 0xFF] ^ (crc >> 8);
  }
  return (~crc) & 0xFFFFFFFF;
}
