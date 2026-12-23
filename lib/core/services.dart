import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// The handful of phone features the screens use, behind one seam so tests
/// can run without them.
abstract class Services {
  Future<void> share(String fileName, List<int> bytes, {String mime});
  Future<bool> saveAs(String fileName, List<int> bytes);
  Future<(String name, Uint8List bytes)?> pickFile();
  void keepAwake(bool on);
}

class PhoneServices implements Services {
  @override
  Future<void> share(String fileName, List<int> bytes, {String mime = 'application/octet-stream'}) async {
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(Uint8List.fromList(bytes), name: fileName, mimeType: mime)],
      fileNameOverrides: [fileName],
    ));
  }

  @override
  Future<bool> saveAs(String fileName, List<int> bytes) async {
    final uri = await FilePicker.saveFile(fileName: fileName, bytes: Uint8List.fromList(bytes));
    return uri != null;
  }

  @override
  Future<(String, Uint8List)?> pickFile() async {
    final f = await FilePicker.pickFile();
    if (f == null) return null;
    return (f.name, await f.xFile.readAsBytes());
  }

  @override
  void keepAwake(bool on) {
    WakelockPlus.toggle(enable: on).catchError((_) {});
  }
}

class NoServices implements Services {
  final List<(String, List<int>)> shared = [];
  (String, Uint8List)? nextPick;

  @override
  Future<void> share(String fileName, List<int> bytes, {String mime = ''}) async => shared.add((fileName, bytes));
  @override
  Future<bool> saveAs(String fileName, List<int> bytes) async {
    shared.add((fileName, bytes));
    return true;
  }

  @override
  Future<(String, Uint8List)?> pickFile() async => nextPick;
  @override
  void keepAwake(bool on) {}
}
