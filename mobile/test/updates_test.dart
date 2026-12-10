import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/updates.dart';
import 'package:material_ui/material_ui.dart';

Map<String, dynamic> release(String tag, List<String> files) => {
  'tag_name': tag,
  'assets': [
    for (final file in files) {'name': file, 'state': 'uploaded'},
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

  testWidgets(
    'update check uses installed version and opens the compatible APK',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? opened;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'updateInfo') {
          return {
            'version': '0.6.3',
            'abis': ['arm64-v8a'],
          };
        }
        if (call.method == 'openUrl') opened = call.arguments as String;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      var latest = 'v0.6.2';
      await tester.pumpWidget(
        MaterialApp(
          home: UpdatesPage(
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
      expect(find.text('Скачать APK'), findsNothing);

      latest = 'v0.6.4';
      await tester.tap(find.text('Проверить обновления'));
      await tester.pumpAndSettle();
      expect(find.text('Доступна версия 0.6.4.'), findsOneWidget);
      await tester.tap(find.text('Скачать APK'));
      await tester.pumpAndSettle();
      expect(
        opened,
        'https://github.com/mLeviGen/lettlist/releases/download/v0.6.4/LettList-arm64-v8a.apk',
      );
    },
  );
}
