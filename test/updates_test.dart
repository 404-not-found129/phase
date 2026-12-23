import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phase_tuner/core/phone_updates.dart';
import 'package:phase_tuner/core/updates.dart';
import 'package:phase_tuner/core/version.dart';

void main() {
  final apk = List<int>.generate(300000, (i) => (i * 31) & 0xFF);
  Map<String, Object> feed({int build = appBuild + 1, List<int>? of, String? name}) => {
        'app': appPackage,
        'build': build,
        'version': '9.9.9',
        'apk': name ?? 'phase-$build.apk',
        'size': (of ?? apk).length,
        'sha256': sha256.convert(of ?? apk).toString(),
        'notes': ['New things'],
      };

  test('the version shown in the app is the version that is built', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('\nversion: $appVersion+$appBuild\n'));
  });

  test('addresses people type', () {
    const gh = 'https://github.com/someone/phase/releases/latest/download/update.json';
    expect(feedAddress('someone/phase').toString(), gh);
    expect(feedAddress('https://github.com/someone/phase').toString(), gh);
    expect(feedAddress('github.com/someone/phase/releases').toString(), gh);
    expect(feedAddress(' 192.168.1.20:8080 ').toString(), 'http://192.168.1.20:8080/update.json');
    expect(feedAddress('http://192.168.1.20:8080/').toString(), 'http://192.168.1.20:8080/update.json');
    expect(feedAddress('example.com/phase/update.json').toString(), 'https://example.com/phase/update.json');
    for (final bad in ['', 'hello there', 'http://example.com/update.json', 'http://192.168.1.999/', 'ftp://192.168.1.2/', 'github.com/someone']) {
      expect(feedAddress(bad), isNull, reason: bad);
    }
  });

  test('a feed must be complete, ours, and point somewhere allowed', () {
    final from = Uri.parse('https://example.com/a/update.json');
    UpdateInfo parse(Object j) => UpdateInfo.parse(utf8.encode(jsonEncode(j)), from);
    expect(parse(feed()).apk.toString(), 'https://example.com/a/phase-${appBuild + 1}.apk');
    expect(() => parse(feed()..['app'] = 'other'), throwsFormatException);
    expect(() => parse(feed()..remove('sha256')), throwsFormatException);
    expect(() => parse(feed(name: 'http://example.com/x.apk')), throwsFormatException);
    expect(() => UpdateInfo.parse(utf8.encode('<html>'), from), throwsFormatException);
    expect(() => UpdateInfo.parse([0xFF, 0xFE, 0x00], from), throwsFormatException);
  });

  group('over a real connection', () {
    late HttpServer server;
    late Directory dir;
    late Updates updates;
    late Map<String, Object> json;
    late List<int> served;
    var downloads = 0;
    String? busy;

    setUp(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      dir = await Directory.systemTemp.createTemp('phase_updates');
      json = feed();
      served = apk;
      downloads = 0;
      busy = null;
      server.listen((r) {
        if (r.uri.path == '/update.json') {
          r.response.write(jsonEncode(json));
        } else if (r.uri.path == '/${json['apk']}') {
          downloads++;
          r.response.add(served);
        } else {
          r.response.statusCode = 404;
        }
        r.response.close();
      });
      final port = server.port;
      updates = Updates(PhoneUpdates(Directory('${dir.path}/u')), address: () => feedAddress('127.0.0.1:$port'), busy: () => busy);
    });
    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    test('finds, downloads and verifies an update, once', () async {
      await updates.auto();
      expect(updates.stage, UpdateStage.ready);
      expect(updates.info!.version, '9.9.9');
      final f = File('${dir.path}/u/phase-${appBuild + 1}.apk');
      expect(f.readAsBytesSync(), apk);

      final again = Updates(updates.port, address: updates.address, busy: () => null);
      await again.auto();
      expect(again.stage, UpdateStage.ready);
      expect(downloads, 1, reason: 'the finished file is used again after a restart');

      busy = 'Disconnect first';
      await updates.install();
      expect(updates.problem, 'Disconnect first');
    });

    test('ignores the version already installed and older ones', () async {
      for (final b in [appBuild, appBuild - 1]) {
        json = feed(build: b);
        await updates.auto();
        expect(updates.stage, UpdateStage.current);
      }
      expect(downloads, 0);
    });

    test('throws away a file that is not the one described', () async {
      for (final wrong in [
        [...apk]..[1000] ^= 1,
        apk.sublist(0, 1000),
        [...apk, 1],
      ]) {
        served = wrong;
        await updates.check();
        await updates.download();
        expect(updates.stage, UpdateStage.available);
        expect(updates.problem, contains('thrown away'));
        expect(Directory('${dir.path}/u').listSync().where((e) => e.path.endsWith('.apk')), isEmpty);
      }
      served = apk;
      await updates.download();
      expect(updates.stage, UpdateStage.ready);
    });

    test('says so when nothing answers, and stays quiet at start-up', () async {
      await server.close(force: true);
      await updates.auto();
      expect((updates.stage, updates.problem), (UpdateStage.idle, null));
      await updates.check();
      expect(updates.problem, contains('Could not reach'));
    });
  });
}
