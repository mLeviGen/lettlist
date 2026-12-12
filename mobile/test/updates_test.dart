import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/updates.dart';
import 'package:material_ui/material_ui.dart';

final fixture = Uint8List.fromList([1, 2, 3, 4]);

Map<String, dynamic> release(String tag, List<String> files) => {
  'tag_name': tag,
  'assets': [
    for (final file in files)
      {
        'name': file,
        'state': 'uploaded',
        'size': fixture.length,
        'digest': 'sha256:${sha256.convert(fixture)}',
      },
  ],
};

void main() {
  test('release comparison is numeric and APK selection respects ABI', () {
    expect(AppVersion.parse('v0.6.10').compareTo(AppVersion.parse('0.6.9')), 1);
    final files = release('v0.6.10', [
      'LettList.exe',
      'LettList-x86_64.apk',
      'LettList-arm64-v8a.apk',
    ]);
    expect(AndroidRelease.fromJson(files, ['x86']).apk, isNull);
    expect(
      AndroidRelease.fromJson(files, [
        'arm64-v8a',
        'armeabi-v7a',
      ]).apk?.pathSegments.last,
      'LettList-arm64-v8a.apk',
    );
    expect(
      AndroidRelease.fromJson(
        release('v0.6.10', ['LettList-0.6.10-Android.apk']),
        ['armeabi-v7a'],
      ).apk?.pathSegments.last,
      'LettList-0.6.10-Android.apk',
    );
  });

  test('published preview is selected only by the matching pilot build', () {
    const tag = 'v0.7.10-android-update-test.1';
    final preview = release(tag, ['LettList-Android.apk'])
      ..['prerelease'] = true;
    expect(() => AndroidRelease.fromJson(preview, []), throwsFormatException);
    final parsed = AndroidRelease.fromJson(preview, [], testTag: tag);
    expect(parsed.version.toString(), '0.7.10');
    expect(parsed.apk?.pathSegments, contains(tag));
    expect(parsed.canInstall, isTrue);
  });

  test('APK download validates GitHub redirects, size and digest', () async {
    final directory = await Directory.systemTemp.createTemp(
      'lettlist-apk-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final releaseInfo = AndroidRelease.fromJson(
      release('v0.7.10', ['LettList-Android.apk']),
      [],
    );
    final target = File('${directory.path}/LettList-update.apk');
    var bytes = fixture;
    var downloadHost = 'release-assets.githubusercontent.com';
    final client = MockClient((req) async {
      expect(req.followRedirects, isFalse);
      if (req.url.host == 'github.com') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://$downloadHost/asset'},
        );
      }
      return http.Response.bytes(bytes, 200);
    });
    addTearDown(client.close);

    final progress = <double>[];
    await downloadAndroidUpdate(
      releaseInfo,
      directory,
      progress.add,
      client: client,
    );
    expect(await target.readAsBytes(), fixture);
    expect(progress.last, 1);
    await target.delete();
    bytes = Uint8List.fromList([4, 3, 2, 1]);
    await expectLater(
      downloadAndroidUpdate(releaseInfo, directory, (_) {}, client: client),
      throwsFormatException,
    );
    expect(await target.exists(), isFalse);
    expect(await directory.list().toList(), isEmpty);
    downloadHost = 'unlisted.example';
    await expectLater(
      downloadAndroidUpdate(releaseInfo, directory, (_) {}, client: client),
      throwsFormatException,
    );
  });

  testWidgets(
    'compatible APK is downloaded in app and handed to the native installer',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final installedRequests = <String>[];
      String? downloaded;
      var allowed = false;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'updateInfo') {
          return {
            'version': '0.6.3',
            'abis': ['arm64-v8a'],
          };
        }
        expect(call.method, isNot('openUrl'));
        if (call.method == 'updateDirectory') return '/cache/updates';
        if (call.method == 'installUpdate') {
          installedRequests.add(call.arguments as String);
          return allowed;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      var latest = 'v0.6.2';
      await tester.pumpWidget(
        MaterialApp(
          home: UpdatesPage(
            download: (release, directory, progress) async {
              expect(directory.path, '/cache/updates');
              downloaded = release.apk.toString();
              progress(1);
            },
            loadRelease: (abis) async => AndroidRelease.fromJson(
              release(latest, ['LettList-arm64-v8a.apk']),
              abis,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Установлена версия 0.6.3'), findsOneWidget);
      await tester.tap(find.text('Проверить обновления'));
      await tester.pumpAndSettle();
      expect(find.text('Обновлений нет.'), findsOneWidget);
      expect(find.text('Скачать и установить'), findsNothing);

      latest = 'v0.6.4';
      await tester.tap(find.text('Проверить обновления'));
      await tester.pumpAndSettle();
      expect(find.text('Доступна версия 0.6.4.'), findsOneWidget);
      await tester.tap(find.text('Скачать и установить'));
      await tester.pumpAndSettle();
      expect(
        downloaded,
        'https://github.com/mLeviGen/lettlist/releases/download/v0.6.4/LettList-arm64-v8a.apk',
      );
      expect(installedRequests, ['0.6.4']);
      expect(
        find.textContaining('Разреши установку для LettList'),
        findsOneWidget,
      );
      allowed = true;
      await tester.tap(find.text('Установить'));
      await tester.pumpAndSettle();
      expect(installedRequests, ['0.6.4', '0.6.4']);
      expect(
        find.text('Подтверди обновление в установщике Android.'),
        findsOneWidget,
      );
    },
  );
}
