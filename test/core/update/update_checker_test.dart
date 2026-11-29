import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rivero/core/update/update_checker.dart';

String release({
  String tag = 'v1.2.7-21',
  String host = 'github.com',
  String asset = 'rivero-v1.2.7-21.apk',
}) => jsonEncode({
  'tag_name': tag,
  'html_url': 'https://github.com/scap3sh4rk/Rivero/releases/tag/$tag',
  'body': 'Plan payments in parts',
  'assets': [
    {
      'name': 'rivero-ios-unsigned.ipa',
      'size': 10,
      'browser_download_url': 'https://$host/x.ipa',
    },
    {
      'name': asset,
      'size': 1234,
      'browser_download_url':
          'https://$host/scap3sh4rk/Rivero/releases/download/$tag/$asset',
    },
  ],
});

void main() {
  test('a newer build is offered with its APK', () {
    final u = UpdateChecker.parse(release(), 20)!;
    expect(u.version, '1.2.7');
    expect(u.build, 21);
    expect(u.apkSize, 1234);
    expect(u.apkUrl.host, 'github.com');
    expect(u.notes, 'Plan payments in parts');
  });

  test('the same or an older build is not offered', () {
    expect(UpdateChecker.parse(release(), 21), isNull);
    expect(UpdateChecker.parse(release(), 30), isNull);
  });

  test('only an APK on github.com over https, from a well-formed tag', () {
    expect(UpdateChecker.parse(release(host: 'evil.example'), 1), isNull);
    expect(UpdateChecker.parse(release(asset: 'rivero.aab'), 1), isNull);
    expect(UpdateChecker.parse(release(tag: 'latest'), 1), isNull);
    expect(UpdateChecker.parse('not json', 1), isNull);
  });

  test('a download of the wrong size is refused and deleted', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((r) {
      r.response
        ..add(List<int>.filled(r.uri.path.contains('short') ? 10 : 1234, 7))
        ..close();
    });
    final dir = await Directory.systemTemp.createTemp('rivero-update');
    addTearDown(() => dir.delete(recursive: true));
    AppUpdate at(String path) => AppUpdate(
      version: '1.2.7',
      build: 21,
      apkUrl: Uri.parse('http://127.0.0.1:${server.port}/$path'),
      apkSize: 1234,
      notes: '',
      pageUrl: Uri.parse('https://github.com'),
    );
    final ok = await const UpdateChecker().download(
      at('full.apk'),
      File('${dir.path}/a.apk'),
    );
    expect(ok.lengthSync(), 1234);
    final short = File('${dir.path}/b.apk');
    await expectLater(
      const UpdateChecker().download(at('short.apk'), short),
      throwsA(isA<UpdateException>()),
    );
    expect(short.existsSync(), isFalse);
  });

  test("the dialog shows the release's What's new as plain text", () {
    const body = '''
## Rivero — Your Money - In Flow

**Rivero is private.**

### What's new in this release
- Log plan payments **anywhere**, in parts
- See [the docs](https://example.com)

### Why you'll like it
- One honest number
''';
    expect(
      UpdateChecker.plainNotes(body),
      '• Log plan payments anywhere, in parts\n• See the docs',
    );
  });
}
