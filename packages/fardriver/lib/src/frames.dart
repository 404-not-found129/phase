/// Framing for both directions of the controller link.
library;

import 'dart:typed_data';

import 'address_map.dart';
import 'crc.dart';

const int frameStart = 0xAA;
const int frameLength = 16;

/// Something the decoder recognised in the incoming byte stream.
sealed class LinkEvent {
  const LinkEvent();
}

/// A CRC-checked 16-byte frame in the current protocol.
final class StatusFrame extends LinkEvent {
  const StatusFrame(this.id, this.words);

  /// 0..54 for memory blocks, 56..87 for the second settings section.
  final int id;

  /// Six little-endian words.
  final List<int> words;

  /// Start address of the block, when [id] is a memory block.
  int? get address => id < flashReadAddr.length ? flashReadAddr[id] : null;

  bool get isSecondSection =>
      id >= secondSectionFirstId && id <= secondSectionLastId;
}

/// A frame from an older controller generation (big-endian words, plain sum
/// check). Recognised so the app can say so; not interpreted.
final class LegacyFrame extends LinkEvent {
  const LegacyFrame(this.index, this.bytes);
  final int index;
  final Uint8List bytes;
}

/// Bootloader acknowledgement seen during a firmware transfer.
final class UpgradeAck extends LinkEvent {
  const UpgradeAck(this.code, this.index, this.blockCrc);

  /// Equals [index] on success; 0x7C..0x7E are error codes.
  final int code;
  final int index;
  final Uint8List blockCrc;

  bool get ok => code == index && code < 0x7C;
}

/// Bytes arrived but none of them belong to a frame. A dongle that has not
/// been greeted repeats a short filler payload a few times a second.
final class IdleFiller extends LinkEvent {
  const IdleFiller();
}

/// The Bluetooth module answered as if it were in its AT command mode.
final class AdapterInAtMode extends LinkEvent {
  const AdapterInAtMode();
}

/// Turns notification payloads into [LinkEvent]s. Payloads can carry half a
/// frame, two frames, or noise; the decoder resynchronises on 0xAA.
class FrameDecoder {
  final List<int> _buf = [];

  int goodFrames = 0;
  int rejectedFrames = 0;
  int discardedBytes = 0;

  static const List<int> _atVersion = [0x41, 0x54, 0x2B, 0x56, 0x45, 0x52]; // AT+VER

  List<LinkEvent> feed(List<int> chunk) {
    final out = <LinkEvent>[];
    if (_contains(chunk, _atVersion)) out.add(const AdapterInAtMode());
    _buf.addAll(chunk);
    final before = goodFrames;

    while (true) {
      final start = _buf.indexOf(frameStart);
      if (start < 0) {
        discardedBytes += _buf.length;
        _buf.clear();
        break;
      }
      if (start > 0) {
        discardedBytes += start;
        _buf.removeRange(0, start);
      }
      if (_buf.length < frameLength) break;

      final event = _tryFrame();
      if (event != null) {
        out.add(event);
        goodFrames++;
        _buf.removeRange(0, frameLength);
      } else {
        rejectedFrames++;
        discardedBytes++;
        _buf.removeAt(0);
      }
    }

    if (goodFrames == before && chunk.isNotEmpty && !chunk.contains(frameStart)) {
      out.add(const IdleFiller());
    }
    return out;
  }

  LinkEvent? _tryFrame() {
    final b1 = _buf[1];
    if (b1 & 0x80 != 0) {
      final crc = crc16(_buf, end: 14);
      if ((crc & 0xFF) != _buf[14] || (crc >> 8) != _buf[15]) return null;
      return StatusFrame(b1 & 0x7F, [
        for (var i = 2; i < 14; i += 2) _buf[i] | (_buf[i + 1] << 8),
      ]);
    }
    final sum = sum16(_buf, end: 14);
    if (sum != ((_buf[14] << 8) | _buf[15])) return null;
    final bytes = Uint8List.fromList(_buf.sublist(0, frameLength));
    if (b1 == 0x1F) {
      return UpgradeAck(bytes[2], bytes[3], Uint8List.sublistView(bytes, 4, 12));
    }
    if (b1 < 0x38) return LegacyFrame(b1, bytes);
    return null;
  }

  static bool _contains(List<int> hay, List<int> needle) {
    for (var i = 0; i + needle.length <= hay.length; i++) {
      var hit = true;
      for (var k = 0; k < needle.length; k++) {
        if (hay[i + k] != needle[k]) {
          hit = false;
          break;
        }
      }
      if (hit) return true;
    }
    return false;
  }
}

/// Frames the app is able to send. There is deliberately no general
/// "system command" builder: the command register also triggers factory
/// reset and pin resets, and nothing here should be able to reach those.
abstract final class Tx {
  /// 8-byte command frame: `AA cmd ~cmd sub v1 v2 sum ~sum`.
  static List<int> command(int cmd, int sub, int v1, int v2) {
    final body = [frameStart, cmd & 0xFF, (~cmd) & 0xFF, sub & 0xFF, v1 & 0xFF, v2 & 0xFF];
    final s = sum16(body) & 0xFF;
    return [...body, s, (~s) & 0xFF];
  }

  /// First greeting after subscribing. Without a greeting the dongle sends
  /// only filler.
  static final List<int> open = List.unmodifiable(command(0x13, 0x07, 0x5F, 0x5F));

  /// Repeated while connected; the stream stops a few seconds after the last one.
  static final List<int> keepAlive = List.unmodifiable(command(0x13, 0x07, 0x09, 0x6F));

  /// Asks for frames 56..87 (the second settings section).
  static final List<int> requestSecondSection =
      List.unmodifiable(command(0x13, 0x07, 0x0A, 0x38));

  /// Address write: `AA, 0xC0 + len + 4, addr, addr, payload, crc`.
  static List<int> write(int addr, List<int> payload) {
    assert(payload.isNotEmpty && payload.length <= 56);
    return sealCrc16([frameStart, 0xC0 + payload.length + 4, addr, addr, ...payload]);
  }

  /// Writes one word to working memory. It takes effect at once and is lost
  /// at power-off unless [saveToFlash] follows.
  static List<int> writeWord(int addr, int word) =>
      write(addr, [word & 0xFF, (word >> 8) & 0xFF]);

  /// "Last saved" timestamp the vendor app writes just before saving.
  static List<int> saveStamp(DateTime t) => write(saveStampAddr, [
        (t.year - 2000).clamp(0, 255),
        t.month,
        t.day,
        t.hour,
        t.minute,
        t.second,
      ]);

  /// System command 04: copy working memory to flash.
  static final List<int> saveToFlash =
      List.unmodifiable(write(commandAddr, const [0x88, 0x04]));
}

/// The command register. Only [Tx.saveToFlash] ever targets it.
const int commandAddr = 0xA0;

/// First word of the three-word save timestamp.
const int saveStampAddr = 0x22;

/// Word that counts completed saves.
const int saveCountAddr = 0x05;

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');
