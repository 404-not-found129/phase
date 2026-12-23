import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'version.dart';

/// What a published update says about itself: the contents of update.json.
class UpdateInfo {
  const UpdateInfo({required this.build, required this.version, required this.apk, required this.size, required this.sha256, this.notes = const []});

  final int build;
  final String version;
  final Uri apk;
  final int size;
  final String sha256;
  final List<String> notes;

  String get fileName => 'phase-$build.apk';

  /// Reads a feed fetched from [from]. Throws [FormatException] with a plain
  /// sentence if it is not one of ours or is missing something.
  factory UpdateInfo.parse(List<int> bytes, Uri from) {
    final Object? j;
    try {
      j = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const FormatException('That address did not return an update file.');
    }
    if (j is! Map || j['app'] != appPackage) throw const FormatException('That address did not return an update file for Phase.');
    final build = j['build'], version = j['version'], apk = j['apk'], size = j['size'], sha = j['sha256'], notes = j['notes'];
    if (build is! int ||
        version is! String ||
        apk is! String ||
        size is! int ||
        size <= 0 ||
        size > 300 * 1024 * 1024 ||
        sha is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
      throw const FormatException('The update file is incomplete.');
    }
    final url = from.resolve(apk);
    if (!allowedAddress(url)) throw const FormatException('The update file points somewhere Phase will not download from.');
    return UpdateInfo(
      build: build,
      version: version,
      apk: url,
      size: size,
      sha256: sha,
      notes: notes is List ? [for (final n in notes.take(12)) n.toString()] : const [],
    );
  }
}

/// Https anywhere; plain http only to a computer on the same network.
bool allowedAddress(Uri u) {
  if (u.host.isEmpty) return false;
  if (u.scheme == 'https') return true;
  if (u.scheme != 'http') return false;
  final h = u.host.toLowerCase();
  if (h == 'localhost' || h.endsWith('.local')) return true;
  final parts = h.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.any((p) => p == null || p < 0 || p > 255)) return false;
  final a = parts[0]!, b = parts[1]!;
  return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
}

/// Turns what a person types into the address of an update.json:
/// "owner/repo" or a GitHub page, a computer such as 192.168.1.20:8080, or a
/// full address. Null when it cannot be one.
Uri? feedAddress(String typed) {
  var t = typed.trim();
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
  Uri github(String owner, String repo) =>
      Uri.parse('https://github.com/$owner/${repo.replaceFirst(RegExp(r'\.git$'), '')}/releases/latest/download/update.json');

  final short = RegExp(r'^([A-Za-z0-9][A-Za-z0-9-]*)/([A-Za-z0-9._-]+)$').firstMatch(t);
  if (short != null) return github(short[1]!, short[2]!);
  if (!t.contains('://')) {
    final host = t.split('/').first.split(':').first;
    t = '${allowedAddress(Uri(scheme: 'http', host: host)) ? 'http' : 'https'}://$t';
  }
  final u = Uri.tryParse(t);
  if (u == null || !allowedAddress(u)) return null;
  final seg = u.pathSegments.where((s) => s.isNotEmpty).toList();
  if ((u.host == 'github.com' || u.host == 'www.github.com') && !u.path.endsWith('.json')) {
    return seg.length < 2 ? null : github(seg[0], seg[1]);
  }
  if (u.path.endsWith('.json')) return u;
  return u.replace(pathSegments: [...seg, 'update.json']);
}

enum InstallOutcome { installed, cancelled, needsPermission, failed }

/// The parts of updating that need a network or a phone.
abstract class UpdatePort {
  /// Fetches a small file.
  Future<List<int>> fetch(Uri url);

  /// Downloads [u] and returns its path once size and SHA-256 both match.
  /// A copy that is already complete is used as it is.
  Future<String> download(UpdateInfo u, void Function(double fraction) onProgress);

  /// Hands the file to Android. On success the app is replaced and closed,
  /// so this usually only returns when something else happened.
  Future<(InstallOutcome, String)> install(String path);
}

/// For tests and platforms that cannot update themselves.
class NoUpdates implements UpdatePort {
  @override
  Future<List<int>> fetch(Uri url) async => throw StateError('No network');
  @override
  Future<String> download(UpdateInfo u, void Function(double) onProgress) async => throw StateError('No network');
  @override
  Future<(InstallOutcome, String)> install(String path) async => (InstallOutcome.failed, 'Not available here.');
}

enum UpdateStage { idle, checking, current, available, downloading, ready, installing }

/// Looks for, downloads and installs newer versions of the app.
class Updates extends ChangeNotifier {
  Updates(this.port, {required this.address, required this.busy});

  final UpdatePort port;

  /// The feed to use, or null when none is set.
  final Uri? Function() address;

  /// Why now is a bad time to replace the app, or null.
  final String? Function() busy;

  UpdateStage stage = UpdateStage.idle;
  UpdateInfo? info;
  double progress = 0;
  String? problem;
  String? _path;

  bool get working => stage == UpdateStage.checking || stage == UpdateStage.downloading || stage == UpdateStage.installing;

  void _set(UpdateStage s, {String? problem}) {
    stage = s;
    this.problem = problem;
    notifyListeners();
  }

  /// Forgets what was found, for when the address changes.
  void reset() {
    if (working) return;
    info = null;
    _path = null;
    _set(UpdateStage.idle);
  }

  /// At start-up: look, and fetch if there is something. Says nothing when
  /// there is no network; the rider did not ask.
  Future<void> auto() async {
    if (address() == null || working) return;
    await check(quiet: true);
    if (stage == UpdateStage.available) await download(quiet: true);
  }

  Future<void> check({bool quiet = false}) async {
    if (working) return;
    final url = address();
    if (url == null) return _set(UpdateStage.idle, problem: quiet ? null : 'Set an update address first.');
    _set(UpdateStage.checking);
    try {
      final found = UpdateInfo.parse(await port.fetch(url), url);
      if (found.build <= appBuild) {
        info = null;
        _path = null;
        return _set(UpdateStage.current);
      }
      final same = found.sha256 == info?.sha256;
      info = found;
      if (!same) _path = null;
      _set(_path == null ? UpdateStage.available : UpdateStage.ready);
    } on FormatException catch (e) {
      _set(UpdateStage.idle, problem: quiet ? null : e.message);
    } catch (_) {
      _set(UpdateStage.idle, problem: quiet ? null : 'Could not reach ${url.host}. Check the connection and the address.');
    }
  }

  Future<void> download({bool quiet = false}) async {
    final u = info;
    if (u == null || working) return;
    progress = 0;
    _set(UpdateStage.downloading);
    try {
      _path = await port.download(u, (f) {
        // Whole percents only, so the screen is not rebuilt for every packet.
        if ((f * 100).floor() == (progress * 100).floor()) return;
        progress = f;
        notifyListeners();
      });
      _set(UpdateStage.ready);
    } on FormatException catch (e) {
      _set(UpdateStage.available, problem: e.message);
    } catch (_) {
      _set(UpdateStage.available, problem: quiet ? null : 'The download was interrupted. Try again.');
    }
  }

  Future<void> install() async {
    final p = _path;
    if (p == null || working) return;
    final no = busy();
    if (no != null) return _set(UpdateStage.ready, problem: no);
    _set(UpdateStage.installing);
    try {
      final (outcome, message) = await port.install(p);
      _set(UpdateStage.ready, problem: switch (outcome) {
        InstallOutcome.installed => null,
        InstallOutcome.cancelled => 'The update was cancelled.',
        InstallOutcome.needsPermission => 'Android needs your permission first. Turn on "Allow from this source" for Phase, come back, and press Update again.',
        InstallOutcome.failed => message,
      });
    } catch (e) {
      _set(UpdateStage.ready, problem: 'Android could not install the update.');
    }
  }
}
