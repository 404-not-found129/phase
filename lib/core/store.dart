import 'dart:convert';
import 'dart:io';

/// Where the app keeps its files. Everything is plain JSON or CSV so it can
/// be inspected, backed up or moved by hand.
abstract class Store {
  Future<String?> read(String name);
  Future<void> write(String name, String text);
  Future<void> delete(String name);

  /// File names directly inside [dir].
  Future<List<(String name, int bytes)>> list(String dir);
  Future<void> append(String name, String text);

  Future<Map<String, dynamic>?> readJson(String name) async {
    final t = await read(name);
    if (t == null) return null;
    try {
      return (jsonDecode(t) as Map).cast<String, dynamic>();
    } on FormatException {
      return null;
    }
  }

  Future<void> writeJson(String name, Map<String, dynamic> data) => write(name, jsonEncode(data));
}

class FileStore extends Store {
  FileStore(this.root);
  final Directory root;

  File _f(String name) => File('${root.path}/$name');

  @override
  Future<String?> read(String name) async {
    final f = _f(name);
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> write(String name, String text) async {
    final f = _f(name);
    await f.parent.create(recursive: true);
    // Write beside the target and rename, so a crash never leaves half a file.
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<void> append(String name, String text) async {
    final f = _f(name);
    await f.parent.create(recursive: true);
    await f.writeAsString(text, mode: FileMode.append);
  }

  @override
  Future<void> delete(String name) async {
    final f = _f(name);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<List<(String, int)>> list(String dir) async {
    final d = Directory('${root.path}/$dir');
    if (!await d.exists()) return [];
    final out = <(String, int)>[];
    await for (final e in d.list()) {
      if (e is File && !e.path.endsWith('.tmp')) out.add((e.uri.pathSegments.last, await e.length()));
    }
    return out;
  }
}

class MemoryStore extends Store {
  final Map<String, String> files = {};

  @override
  Future<String?> read(String name) async => files[name];
  @override
  Future<void> write(String name, String text) async => files[name] = text;
  @override
  Future<void> append(String name, String text) async => files[name] = (files[name] ?? '') + text;
  @override
  Future<void> delete(String name) async => files.remove(name);
  @override
  Future<List<(String, int)>> list(String dir) async => [
        for (final e in files.entries)
          if (e.key.startsWith('$dir/') && !e.key.substring(dir.length + 1).contains('/'))
            (e.key.substring(dir.length + 1), e.value.length),
      ];
}
