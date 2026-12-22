import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/updates.dart';
import 'package:material_ui/material_ui.dart';

const _sha = 'e3ed2aafd3aab764389670f3ba1debda1432f3f8a88f7289f5451074e57103e0';

Map<String, dynamic> release(String tag, List<String> files) => {
  'tag_name': tag,
  'body': '## What\'s new\n\n- **Faster** sync\n- Fixed `covers`',
  'assets': [
    for (final file in files)
      {
        'name': file,
        'state': 'uploaded',
        'size': 1234,
        'digest': 'sha256:$_sha',
      },
  ],
};

void main() {
  test('release comparison is numeric and assets match the platform', () {
    expect(AppVersion.parse('v0.6.10').compareTo(AppVersion.parse('0.6.9')), 1);
    final files = release('v0.6.10', [
      'LettList.exe',
      'LettList-x86_64.apk',
      'LettList-arm64-v8a.apk',
    ]);
    ReleaseInfo android(Map<String, dynamic> data, List<String> abis) =>
        ReleaseInfo.fromJson(
          data,
          platform: UpdatePlatform.android,
          abis: abis,
        );
    expect(android(files, ['x86']).asset, isNull);
    expect(
      android(files, ['arm64-v8a', 'armeabi-v7a']).assetName,
      'LettList-arm64-v8a.apk',
    );
    final current = release('v1.0.2', [
      'LettList-Android.apk',
      'LettList-Windows-x64.zip',
    ]);
    final apk = android(current, ['armeabi-v7a']);
    expect(apk.assetName, 'LettList-Android.apk');
    expect(apk.sha256, _sha);
    expect(apk.size, 1234);
    expect(
      apk.asset.toString(),
      'https://github.com/mLeviGen/lettlist/releases/download/v1.0.2/LettList-Android.apk',
    );
    final windows = ReleaseInfo.fromJson(
      current,
      platform: UpdatePlatform.windows,
    );
    expect(windows.assetName, 'LettList-Windows-x64.zip');
    expect(
      ReleaseInfo.fromJson(files, platform: UpdatePlatform.windows).asset,
      isNull,
    );
  });

  testWidgets('updates page checks the installed version and shows notes', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? opened;
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'updateInfo') {
        return {
          'version': '1.0.1',
          'abis': ['arm64-v8a'],
        };
      }
      if (call.method == 'openUrl') opened = call.arguments as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    var latest = 'v1.0.1';
    final u = Updater(
      platform: UpdatePlatform.android,
      fetch: () async => release(latest, ['LettList-Android.apk']),
    );
    addTearDown(u.dispose);

    await tester.pumpWidget(MaterialApp(home: UpdatesPage(source: u)));
    await tester.pumpAndSettle();
    expect(find.text('LettList 1.0.1'), findsOneWidget);
    expect(find.text('Установлена последняя версия'), findsOneWidget);
    expect(find.text('Обновить до 1.0.2'), findsNothing);

    latest = 'v1.0.2';
    await tester.tap(find.text('Проверить'));
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 1.0.2'), findsOneWidget);
    expect(find.text('Обновить до 1.0.2'), findsOneWidget);
    expect(find.textContaining('Faster sync'), findsOneWidget);
    expect(find.textContaining("What's new"), findsNothing);
    expect(updatesMenuSubtitle(u), 'Доступна версия 1.0.2');

    await tester.tap(find.text('Все версии на GitHub'));
    await tester.pumpAndSettle();
    expect(opened, 'https://github.com/mLeviGen/lettlist/releases/tag/v1.0.2');
  });

  testWidgets('banner hides a skipped version', (tester) async {
    final u = Updater(
      platform: UpdatePlatform.windows,
      fetch: () async => release('v9.0.0', ['LettList-Windows-x64.zip']),
    );
    addTearDown(u.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: UpdateBanner(source: u))),
    );
    await u.check();
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 9.0.0'), findsOneWidget);
    await tester.tap(find.text('Позже'));
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 9.0.0'), findsNothing);
  });

  testWidgets('desktop card and title pill follow the update state', (
    tester,
  ) async {
    final u = Updater(
      platform: UpdatePlatform.windows,
      fetch: () async => release('v9.0.0', ['LettList-Windows-x64.zip']),
    );
    addTearDown(u.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              UpdateCard(source: u),
              Flexible(child: UpdateTitlePill(source: u)),
            ],
          ),
        ),
      ),
    );
    expect(find.textContaining('9.0.0'), findsNothing);
    await u.check();
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 9.0.0'), findsOneWidget);
    expect(find.text('Позже'), findsOneWidget);
    expect(find.byKey(const ValueKey('update-pill')), findsNothing);

    // Идёт загрузка: карточку заменяет капсула в заголовке окна.
    u.state = UpdateState.downloading;
    u.progress = 0.42;
    u.notifyListeners();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Доступна версия 9.0.0'), findsNothing);
    expect(find.text('Обновление 9.0.0 · 42%'), findsOneWidget);

    u.state = UpdateState.available;
    u.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Позже'));
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 9.0.0'), findsNothing);
  });
}
