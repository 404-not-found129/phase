/// Controller memory as the app sees it: a live, still-filling view while
/// connected, and immutable images for backups and comparisons.
library;

import 'dart:typed_data';

import 'address_map.dart';
import 'fields.dart';

/// An immutable copy of everything read from a controller.
class MemoryImage {
  MemoryImage(Map<int, int> words, {List<int>? second})
      : words = Map.unmodifiable(words),
        second = second == null ? null : List.unmodifiable(second);

  /// Address to 16-bit word.
  final Map<int, int> words;

  /// The 192-word second section, when the controller sent it.
  final List<int>? second;

  int? operator [](int addr) => words[addr];

  bool has(Field f) => words.containsKey(f.addr);

  int? raw(Field f) {
    final w = words[f.addr];
    return w == null ? null : f.raw(w);
  }

  double? value(Field f) {
    final w = words[f.addr];
    return w == null ? null : f.value(w);
  }

  double? valueOf(String id) => value(field(id));
  int? rawOf(String id) => raw(field(id));

  Map<String, dynamic> toJson() => {
        'words': {
          for (final a in (words.keys.toList()..sort()))
            '0x${a.toRadixString(16).padLeft(2, '0').toUpperCase()}': words[a],
        },
        if (second != null) 'second': second,
      };

  factory MemoryImage.fromJson(Map<String, dynamic> json) {
    final raw = (json['words'] as Map).cast<String, dynamic>();
    return MemoryImage(
      {for (final e in raw.entries) int.parse(e.key.substring(2), radix: 16): (e.value as num).toInt() & 0xFFFF},
      second: (json['second'] as List?)?.map((e) => (e as num).toInt() & 0xFFFF).toList(),
    );
  }

  /// Size of the vendor app's settings export.
  static const int hebLength = 696;

  /// The image in the vendor app's `.heb` layout, so a backup made here can
  /// be loaded by the official software. Null unless every word it needs,
  /// including the second section, was read.
  Uint8List? toHeb() {
    if (second == null || second!.length != secondSectionWords) return null;
    if (hebAddrs.any((a) => !words.containsKey(a))) return null;
    final data = ByteData(hebLength);
    var o = 0;
    for (final a in hebAddrs) {
      data.setUint16(o, words[a]!, Endian.little);
      o += 2;
    }
    for (final w in second!) {
      data.setUint16(o, w, Endian.little);
      o += 2;
    }
    return data.buffer.asUint8List();
  }

  /// Reads a `.heb` file. It holds settings only, so runtime words are absent.
  static MemoryImage fromHeb(List<int> bytes) {
    if (bytes.length != hebLength) {
      throw FormatException('A .heb file is $hebLength bytes; this one is ${bytes.length}.');
    }
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    final words = <int, int>{};
    var o = 0;
    for (final a in hebAddrs) {
      words[a] = data.getUint16(o, Endian.little);
      o += 2;
    }
    final second = <int>[];
    for (var i = 0; i < secondSectionWords; i++) {
      second.add(data.getUint16(o, Endian.little));
      o += 2;
    }
    return MemoryImage(words, second: second);
  }

  /// Fields whose raw value differs between this image and [other].
  List<FieldDiff> diff(MemoryImage other, {bool Function(Field f)? where}) {
    final out = <FieldDiff>[];
    for (final f in fields) {
      if (where != null && !where(f)) continue;
      final a = raw(f);
      final b = other.raw(f);
      if (a == null || b == null || a == b) continue;
      out.add(FieldDiff(f, a, b));
    }
    return out;
  }
}

class FieldDiff {
  const FieldDiff(this.field, this.from, this.to);
  final Field field;
  final int from;
  final int to;
}

/// The memory of a connected controller, updated as status frames arrive.
class ControllerMemory {
  final Map<int, int> _words = {};
  final Map<int, int> _reads = {};
  final Map<int, int> _streak = {};
  final List<int?> _second = List.filled(secondSectionWords, null);

  int? word(int addr) => _words[addr];

  /// How many times the block starting at [block] has been received.
  int reads(int block) => _reads[block] ?? 0;

  /// Stores six words read from [block]. Returns true if any stable
  /// (non-volatile) word differs from the previous read.
  bool putBlock(int block, List<int> six) {
    var changed = false;
    final first = !_reads.containsKey(block);
    for (var i = 0; i < 6; i++) {
      final a = block + i;
      final v = six[i] & 0xFFFF;
      if (!first && _words[a] != v && !volatileAddrs.contains(a)) changed = true;
      _words[a] = v;
    }
    _reads[block] = (_reads[block] ?? 0) + 1;
    _streak[block] = (first || changed) ? 1 : (_streak[block] ?? 0) + 1;
    return changed;
  }

  void putSecond(int frameId, List<int> six) {
    final base = (frameId - secondSectionFirstId) * 6;
    for (var i = 0; i < 6; i++) {
      _second[base + i] = six[i] & 0xFFFF;
    }
  }

  /// Every parameter block has been read at least twice running with the
  /// same settings in it.
  bool get complete => parameterBlocks.every((b) => (_streak[b] ?? 0) >= 2);

  double get progress =>
      parameterBlocks.where((b) => (_streak[b] ?? 0) >= 2).length / parameterBlocks.length;

  bool get secondComplete => !_second.contains(null);

  MemoryImage image() => MemoryImage(
        Map.of(_words),
        second: secondComplete ? _second.cast<int>().toList() : null,
      );

  void clear() {
    _words.clear();
    _reads.clear();
    _streak.clear();
    _second.fillRange(0, _second.length, null);
  }
}
