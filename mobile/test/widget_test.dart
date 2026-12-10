import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:lettlist/themes.dart';
import 'package:lettlist/ui_parts.dart';
import 'package:material_ui/material_ui.dart';

class _ScreenLibrary extends MobileLibrary {
  _ScreenLibrary(super.file);

  @override
  void opened(Fields title) {}
}

class _ProfileScreenLibrary extends _ScreenLibrary {
  _ProfileScreenLibrary(super.file);

  @override
  Future<void> setProfile(String name, String handle) async {
    profileName = name.trim();
    profileHandle = handle.trim().replaceFirst(RegExp(r'^@+'), '').trim();
    notifyListeners();
  }
}

void main() {
  testWidgets('phone tabs fit above the system navigation and switch selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    final folder = Directory.systemTemp.createTempSync('lettlist-tabs-');
    final library = _ScreenLibrary(File('${folder.path}/library.json'));
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();

    final tabs = find.byType(LettListTabs);
    final buttons = find.descendant(of: tabs, matching: find.byType(InkWell));
    expect(buttons, findsNWidgets(3));
    final first = tester.getRect(buttons.first);
    final last = tester.getRect(buttons.last);
    expect(first.width, closeTo(last.width, 0.1));
    expect(first.height, greaterThanOrEqualTo(48));
    expect(first.left, closeTo(320 - last.right, 0.1));
    expect(last.bottom, lessThan(640 - 24));
    expect(tester.widget<LettListTabs>(tabs).selectedIndex, 0);

    await tester.tapAt(last.bottomRight - const Offset(14, 14));
    await tester.pumpAndSettle();
    expect(tester.widget<LettListTabs>(tabs).selectedIndex, 2);
    expect(find.text('История просмотра'), findsOneWidget);

    await tester.tap(find.text('Очередь'));
    await tester.pumpAndSettle();
    expect(tester.widget<LettListTabs>(tabs).selectedIndex, 0);
    expect(find.text('Очередь просмотра'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  testWidgets('settings profile can be edited', (tester) async {
    final folder = Directory.systemTemp.createTempSync('lettlist-profile-');
    final library = _ProfileScreenLibrary(File('${folder.path}/library.json'));
    await tester.pumpWidget(MaterialApp(
      theme: buildLettThemeData(themeById('material-dark')),
      home: ThemesPage(library: library, onOpenBridge: () {}),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Профиль и синхронизация'), findsOneWidget);
    expect(find.text('Не подключено'), findsOneWidget);

    await tester.tap(find.byTooltip('Редактировать профиль'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Мария Иванова');
    await tester.enterText(find.byType(TextFormField).at(1), '@maria');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Мария Иванова'), findsOneWidget);
    expect(find.text('@maria'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  test('profile data and device ID survive a reload', () async {
    final folder = Directory.systemTemp.createTempSync('lettlist-profile-store-');
    final file = File('${folder.path}/library.json');
    final library = _ScreenLibrary(file);
    await library.setProfile('Мария Иванова', '@maria');
    final restored = _ScreenLibrary(file);
    await restored.load();
    expect(restored.profileName, 'Мария Иванова');
    expect(restored.profileHandle, 'maria');
    expect(restored.profileDeviceId, library.profileDeviceId);
    library.dispose();
    restored.dispose();
    folder.deleteSync(recursive: true);
  });

  testWidgets('queue, details and tasks fit a phone viewport', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final folder = Directory.systemTemp.createTempSync('lettlist-widget-');
    final file = File('${folder.path}/library.json');
    file.writeAsStringSync(
      '{"records":{"title/example":"{\\"Id\\":\\"example\\",\\"Name\\":\\"Пример тайтла\\",\\"Kind\\":\\"Аниме\\",\\"Episodes\\":[]}"}}',
    );
    final library = _ScreenLibrary(file);
    await tester.runAsync(library.load);
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();
    expect(find.text('Очередь просмотра'), findsOneWidget);
    expect(find.text('Пример тайтла'), findsOneWidget);

    await tester.tap(find.text('Пример тайтла'));
    await tester.pumpAndSettle();
    expect(find.text('Найти в каталоге'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Дела'));
    await tester.pumpAndSettle();
    expect(
      find.text('Добавь первое дело и время напоминания.'),
      findsOneWidget,
    );
    expect(find.text('Таймер'), findsNothing);
    await tester.tap(find.byTooltip('Добавить дело'));
    await tester.pumpAndSettle();
    expect(find.text('Назначить напоминание'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  testWidgets('collections toggle and themes screen switch active theme', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final folder = Directory.systemTemp.createTempSync('lettlist-themes-');
    final file = File('${folder.path}/library.json');
    file.writeAsStringSync(
      '{"records":{"title/col1":"{\\"Id\\":\\"col1\\",\\"Name\\":\\"Весеннее аниме\\",\\"Kind\\":\\"Аниме\\",\\"Collection\\":\\"Весна\\",\\"Episodes\\":[]}"}}',
    );
    final library = _ScreenLibrary(file);
    await tester.runAsync(library.load);
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();

    expect(find.text('Все'), findsOneWidget);
    expect(find.text('Подборки'), findsOneWidget);

    await tester.tap(find.text('Подборки'));
    await tester.pumpAndSettle();
    expect(find.text('Весна'), findsOneWidget);

    await tester.tap(find.text('Все'));
    await tester.pumpAndSettle();
    expect(find.text('Весеннее аниме'), findsOneWidget);

    await tester.tap(find.byTooltip('Темы и настройки'));
    await tester.pumpAndSettle();
    expect(find.text('Темы и настройки'), findsOneWidget);
    expect(find.text('Индиго'), findsOneWidget);

    await tester.tap(find.text('Индиго'));
    await tester.pumpAndSettle();
    expect(library.themeId, 'indigo');

    await tester.scrollUntilVisible(
      find.text('Material Light'),
      240,
      scrollable: find
          .descendant(
            of: find.byType(ThemesPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Material Light'));
    await tester.pumpAndSettle();
    expect(library.themeId, 'material-light');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  testWidgets('floating continue card expands to reveal notes and sequel date', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final folder = Directory.systemTemp.createTempSync('lettlist-continue-');
    final file = File('${folder.path}/library.json');
    file.writeAsStringSync(
      '{"records":{"title/active":"{\\"Id\\":\\"active\\",\\"Name\\":\\"Активный тайтл\\",\\"Kind\\":\\"Аниме\\",\\"Episodes\\":[]}","status/active":"watching"}}',
    );
    final library = _ScreenLibrary(file);
    await tester.runAsync(library.load);
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();

    expect(find.text('Продолжить'), findsOneWidget);
    expect(find.text('Продолжение будет'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('continue-toggle')));
    await tester.pumpAndSettle();

    expect(find.text('Заметки к тайтлу…'), findsOneWidget);
    expect(find.text('Продолжение будет'), findsOneWidget);

    await tester.tap(find.text('Продолжение будет'));
    await tester.pumpAndSettle();
    expect(find.text('Продолжение тайтла'), findsOneWidget);
    expect(find.text('Через неделю'), findsOneWidget);

    await tester.tap(find.text('Через неделю'));
    await tester.pumpAndSettle();
    expect((library.title('active')?['SequelDate'] as int? ?? 0), greaterThan(0));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });
}
