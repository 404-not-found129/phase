import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'updates.dart';

/// Updating on a real phone: plain HTTP requests, a file in the cache, and
/// Android's own package installer.
class PhoneUpdates implements UpdatePort {
  PhoneUpdates(this.dir);
  final Directory dir;

  static const _channel = MethodChannel('app.phasetuner/updates');
  static const _quiet = Duration(seconds: 20);

  Future<HttpClientResponse> _get(HttpClient c, Uri url) async {
    final req = await c.getUrl(url).timeout(_quiet);
    req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final res = await req.close().timeout(_quiet);
    if (res.statusCode != 200) throw HttpException('Status ${res.statusCode}', uri: url);
    return res;
  }

  @override
  Future<List<int>> fetch(Uri url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final out = BytesBuilder();
      await for (final part in (await _get(c, url)).timeout(_quiet)) {
        out.add(part);
        if (out.length > 64 * 1024) throw const FormatException('That address did not return an update file.');
      }
      return out.takeBytes();
    } finally {
      c.close(force: true);
    }
  }

  @override
  Future<String> download(UpdateInfo u, void Function(double) onProgress) async {
    await dir.create(recursive: true);
    final target = File('${dir.path}/${u.fileName}');
    if (await _matches(target, u)) return target.path;
    // Anything else in here is an older update or half of one.
    await for (final e in dir.list()) {
      if (e is File) await e.delete();
    }

    const wrong = FormatException('The download is not the file the update described, so it was thrown away.');
    final part = File('${target.path}.part');
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final out = await part.open(mode: FileMode.write);
    var n = 0;
    try {
      await for (final d in (await _get(c, u.apk)).timeout(_quiet)) {
        n += d.length;
        if (n > u.size) throw wrong;
        await out.writeFrom(d);
        onProgress(n / u.size);
      }
      await out.flush();
    } finally {
      await out.close();
      c.close(force: true);
    }
    if (!await _matches(part, u)) {
      await part.delete();
      throw wrong;
    }
    await part.rename(target.path);
    return target.path;
  }

  static Future<bool> _matches(File f, UpdateInfo u) async {
    if (!await f.exists() || await f.length() != u.size) return false;
    return (await sha256.bind(f.openRead()).first).toString() == u.sha256;
  }

  @override
  Future<(InstallOutcome, String)> install(String path) async {
    final r = await _channel.invokeMapMethod<String, String>('install', {'path': path});
    final outcome = InstallOutcome.values.asNameMap()[r?['outcome']] ?? InstallOutcome.failed;
    return (outcome, r?['message'] ?? 'Android could not install the update.');
  }
}
