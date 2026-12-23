/// Firmware images: inspection, compatibility, and the block transfer.
///
/// The transfer follows community notes on the vendor's updater. Two public
/// sources disagree about the opening handshake and nobody is known to have
/// run an independent implementation against real hardware, so the transfer
/// is only allowed to run against the built-in simulator. Everything else
/// here (reading a file, checking its structure, comparing it with the
/// connected controller) is safe to use with a real bike.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'crc.dart';
import 'frames.dart';
import 'session.dart';
import 'simulator.dart';
import 'telemetry.dart';

/// Flip to true only after the handshake has been confirmed against a
/// capture of the vendor's updater and recovery has been proven on a spare
/// controller.
const bool hardwareFlashingVerified = false;

enum McuFamily {
  f303('256 KB class (GD32F303)', 'H'),
  mid128('128 KB class', null),
  f103('64 KB class (GD32F103)', 'B'),
  bms('Battery management board', null),
  unknown('Unrecognised', null);

  const McuFamily(this.label, this.hardwareChar);
  final String label;

  /// Hardware generation letter known to use this part, if any.
  final String? hardwareChar;
}

enum CheckState { pass, info, warn, fail }

class ImageCheck {
  const ImageCheck(this.title, this.state, this.detail);
  final String title;
  final CheckState state;
  final String detail;
}

enum Compatibility { match, mismatch, unknown }

class FirmwareImage {
  FirmwareImage._(this.name, this.bytes, this.sha256, this.family, this.checks);

  final String name;
  final Uint8List bytes;
  final String sha256;
  final McuFamily family;
  final List<ImageCheck> checks;

  static const int blockSize = 2048;
  static const int appStart = 0x2000;
  static const int tableOffset = 0x3E000;
  static const int tableLength = 484;

  bool get hasFailure => checks.any((c) => c.state == CheckState.fail);

  /// Only the 256 KB layout has a documented transfer.
  bool get transferable => family == McuFamily.f303 && !hasFailure;

  /// The 2 KB blocks that get sent: everything between the bootloader and
  /// the checksum table.
  List<Uint8List> get blocks => [
        for (var o = appStart; o < tableOffset; o += blockSize) Uint8List.sublistView(bytes, o, o + blockSize),
      ];

  Uint8List get table => Uint8List.sublistView(bytes, tableOffset, tableOffset + tableLength);

  static FirmwareImage inspect(String name, List<int> data) {
    final bytes = Uint8List.fromList(data);
    final checks = <ImageCheck>[];
    final sha = crypto.sha256.convert(bytes).toString();

    final McuFamily family;
    if (bytes.length > 262144 || bytes.length < 16384) {
      family = McuFamily.unknown;
    } else if (bytes.length > 131072) {
      family = McuFamily.f303;
    } else if (name.toUpperCase().contains('BMS')) {
      family = McuFamily.bms;
    } else if (bytes.length > 65536) {
      family = McuFamily.mid128;
    } else {
      family = McuFamily.f103;
    }
    checks.add(ImageCheck(
      'File size',
      family == McuFamily.unknown ? CheckState.fail : CheckState.pass,
      family == McuFamily.unknown
          ? '${bytes.length} bytes does not match any known controller image size.'
          : '${bytes.length} bytes: ${family.label}.',
    ));

    if (family == McuFamily.f303) {
      if (bytes.length < tableOffset + tableLength) {
        checks.add(const ImageCheck('Layout', CheckState.fail, 'Too short to hold the checksum table at 0x3E000.'));
      } else {
        final view = ByteData.sublistView(bytes);
        final sp = view.getUint32(appStart, Endian.little);
        final reset = view.getUint32(appStart + 4, Endian.little);
        final okVectors = sp >= 0x20000000 && sp <= 0x20010000 && reset >= 0x08002000 && reset < 0x08040000 && reset.isOdd;
        checks.add(ImageCheck(
          'Start-up vectors',
          okVectors ? CheckState.pass : CheckState.warn,
          okVectors
              ? 'Stack and reset addresses look right for this processor.'
              : 'The first words of the program do not look like a start-up table for this processor.',
        ));

        var match = 0;
        final total = (tableOffset - appStart) ~/ blockSize;
        for (var i = 0; i < total; i++) {
          final o = appStart + i * blockSize;
          final want = view.getUint32(tableOffset + i * 4, Endian.little);
          if (crc32Block(i + 1, Uint8List.sublistView(bytes, o, o + blockSize)) == want) match++;
        }
        checks.add(ImageCheck(
          'Block checksums',
          match == total ? CheckState.pass : (match == 0 ? CheckState.info : CheckState.fail),
          match == total
              ? 'All $total blocks agree with the table stored in the file.'
              : match == 0
                  ? 'The table in this file is not in the form this app knows how to check. '
                      'That is not proof of damage, but the file cannot be confirmed intact.'
                  : 'Only $match of $total blocks agree with the file\'s own table. The file is damaged.',
        ));
      }
    } else if (family != McuFamily.unknown) {
      checks.add(const ImageCheck('Layout', CheckState.info,
          'This image type is recognised, but its transfer has not been documented, so it can only be inspected.'));
    }
    return FirmwareImage._(name, bytes, sha, family, List.unmodifiable(checks));
  }

  /// Whether this image belongs on the controller described by [id].
  Compatibility compatibleWith(Identity id) {
    final want = family.hardwareChar;
    if (family == McuFamily.unknown || want == null) return Compatibility.unknown;
    return id.hardware == want ? Compatibility.match : Compatibility.mismatch;
  }

  /// A well-formed image with meaningless contents, for the demo bike.
  static FirmwareImage demo({String name = 'DEMO_48V70A_H31.bin'}) {
    final b = Uint8List(262144)..fillRange(0, 262144, 0xFF);
    final view = ByteData.sublistView(b);
    var seed = 0x2F6E2B1;
    for (var o = appStart; o < tableOffset; o++) {
      seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
      b[o] = (seed >> 16) & 0xFF;
    }
    view.setUint32(appStart, 0x20005000, Endian.little);
    view.setUint32(appStart + 4, 0x08002101, Endian.little);
    final total = (tableOffset - appStart) ~/ blockSize;
    for (var i = 0; i < total; i++) {
      final o = appStart + i * blockSize;
      view.setUint32(tableOffset + i * 4, crc32Block(i + 1, Uint8List.sublistView(b, o, o + blockSize)), Endian.little);
    }
    return inspect(name, b);
  }
}

enum FlashStage { checking, entering, sending, finishing, restarting, done, failed }

class FlashProgress {
  const FlashProgress(this.stage, this.done, this.total, this.message);
  final FlashStage stage;
  final int done;
  final int total;
  final String message;

  double get fraction => total == 0 ? 0 : done / total;
}

class FlashResult {
  const FlashResult(this.ok, this.message, {this.controllerLeftInUpdateMode = false});
  final bool ok;
  final String message;

  /// The transfer began and did not finish. The controller is waiting in
  /// its updater and must not be switched off.
  final bool controllerLeftInUpdateMode;
}

class FirmwareFlasher {
  FirmwareFlasher(this.session, {this.blockTimeout = const Duration(seconds: 6), this.retries = 3});

  final ControllerSession session;
  final Duration blockTimeout;
  final int retries;

  bool get isSimulated => session.transport is SimulatedController;

  /// Why a transfer cannot start, or null if it can.
  String? blocker(FirmwareImage image) {
    if (!isSimulated && !hardwareFlashingVerified) {
      return 'Sending firmware to a real controller is switched off in this build. '
          'The handshake has not been confirmed on hardware, and a wrong one can leave a controller unable to start.';
    }
    if (!image.transferable) return 'This file did not pass inspection.';
    if (session.phase != LinkPhase.ready) return 'The controller has not been fully read yet.';
    final id = session.identity;
    if (id == null) return 'The controller has not identified itself.';
    if (image.compatibleWith(id) != Compatibility.match) return 'This file is not for this controller.';
    final t = session.telemetry;
    if (t == null || !session.fresh) return 'Live data has stopped arriving.';
    if (t.moving) return 'The wheel is turning.';
    if (t.faultBits != 0) return 'The controller is reporting a fault.';
    if (t.volts < id.hwVolts * 0.72) return 'Battery voltage is low. Charge the pack first.';
    return null;
  }

  Future<FlashResult> flash(FirmwareImage image, {void Function(FlashProgress p)? onProgress}) async {
    void report(FlashStage s, int done, int total, String m) => onProgress?.call(FlashProgress(s, done, total, m));

    report(FlashStage.checking, 0, 1, 'Checking');
    final no = blocker(image);
    if (no != null) {
      report(FlashStage.failed, 0, 1, no);
      return FlashResult(false, no);
    }

    final blocks = image.blocks;
    final total = blocks.length + 1;
    session.pauseTraffic();
    try {
      report(FlashStage.entering, 0, total, 'Starting the updater');
      await session.sendRaw(sealCrc16([frameStart, 0xC6, commandAddr, commandAddr, 0x88, 0x05]));
      await Future<void>.delayed(const Duration(milliseconds: 200));

      for (var i = 0; i < blocks.length; i++) {
        report(FlashStage.sending, i, total, 'Block ${i + 1} of ${blocks.length}');
        if (!await _sendBlock(i + 1, blocks[i])) {
          const m = 'The controller stopped acknowledging blocks. Keep the bike switched on and start the update again.';
          report(FlashStage.failed, i, total, m);
          return const FlashResult(false, m, controllerLeftInUpdateMode: true);
        }
        await session.sendRaw([0x5A, 0xBB, (i + 2) & 0xFF, 0x72, 0x73, 0x74, 0x75, 0x76]);
      }

      report(FlashStage.finishing, blocks.length, total, 'Sending the checksum table');
      final last = Uint8List(FirmwareImage.blockSize)..fillRange(0, FirmwareImage.blockSize, 0xFF);
      last.setRange(0, FirmwareImage.tableLength, image.table);
      last[FirmwareImage.tableLength] = 0xAA;
      last[FirmwareImage.tableLength + 1] = 0x55;
      if (!await _sendBlock(blocks.length + 1, last)) {
        const m = 'The final block was not acknowledged. Keep the bike switched on and start the update again.';
        report(FlashStage.failed, blocks.length, total, m);
        return const FlashResult(false, m, controllerLeftInUpdateMode: true);
      }
    } finally {
      session.resumeTraffic();
    }

    report(FlashStage.restarting, total, total, 'Waiting for the controller to come back');
    final back = await _waitReady(const Duration(seconds: 20));
    if (!back) {
      const m = 'The update was sent but the controller has not started talking again. '
          'Switch the bike off and on, reconnect, and check the firmware version.';
      report(FlashStage.failed, total, total, m);
      return const FlashResult(false, m);
    }
    report(FlashStage.done, total, total, 'Done');
    return const FlashResult(true, 'Firmware updated.');
  }

  Future<bool> _sendBlock(int index, Uint8List data) async {
    final crc = crc32Block(index & 0xFF, data);
    final frame = <int>[
      0x5A, 0xA5, index & 0xFF, ...data, //
      crc & 0xFF, (crc >> 8) & 0xFF, (crc >> 16) & 0xFF, (crc >> 24) & 0xFF,
    ];
    for (var attempt = 0; attempt < retries; attempt++) {
      final ack = session.upgradeAcks.first.timeout(blockTimeout, onTimeout: () => UpgradeAck(0x7E, 0, Uint8List(8)));
      await session.sendRaw(frame);
      final a = await ack;
      if (a.ok && a.index == (index & 0xFF)) return true;
    }
    return false;
  }

  Future<bool> _waitReady(Duration timeout) async {
    // Counted in sleeps rather than wall-clock time so it behaves the same
    // under a test clock.
    for (var waited = Duration.zero; waited < timeout; waited += const Duration(milliseconds: 100)) {
      if (session.fresh) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return session.fresh;
  }
}
