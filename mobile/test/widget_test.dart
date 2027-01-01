import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:lettlist/poster_cache.dart';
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

  String _name = '';
  String _handle = '';

  @override
  String get profileName => _name;

  @override
  String get profileHandle => _handle;

  @override
  Future<void> setProfile(String? name, String? handle) async {
    if (name != null) _name = name.trim();
    if (handle != null) {
      _handle = handle.trim().replaceFirst(RegExp(r'^@+'), '').trim();
    }
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'phone tabs fit above the system navigation and switch selection',
    (tester) async {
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
      expect(buttons, findsNWidgets(4));
      final first = tester.getRect(buttons.first);
      final last = tester.getRect(buttons.last);
      expect(first.width, closeTo(last.width, 0.1));
      expect(first.height, greaterThanOrEqualTo(48));
      expect(first.left, closeTo(320 - last.right, 0.1));
      expect(last.bottom, lessThan(640 - 24));
      expect(tester.widget<LettListTabs>(tabs).selectedIndex, 0);

      await tester.tapAt(last.bottomRight - const Offset(14, 14));
      await tester.pumpAndSettle();
      expect(tester.widget<LettListTabs>(tabs).selectedIndex, 3);
      expect(
        find.descendant(
          of: find.byType(LettSubpageHeader),
          matching: find.text('Ещё'),
        ),
        findsOneWidget,
      );
      expect(find.text('Сервер'), findsNothing);
      expect(find.text('Профиль'), findsOneWidget);
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      expect(find.text('ПРОФИЛЬ И СИНХРОНИЗАЦИЯ'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Войти через LettID'),
        findsOneWidget,
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(tester.widget<LettListTabs>(tabs).selectedIndex, 3);

      await tester.tap(find.text('Статистика'));
      await tester.pumpAndSettle();
      expect(tester.widget<LettListTabs>(tabs).selectedIndex, 2);
      expect(find.text('История просмотра и дела'), findsOneWidget);

      await tester.tap(find.text('Очередь'));
      await tester.pumpAndSettle();
      expect(tester.widget<LettListTabs>(tabs).selectedIndex, 0);
      expect(find.text('Очередь просмотра'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      library.dispose();
      folder.deleteSync(recursive: true);
    },
  );

  testWidgets('profile opens sign-in options from the More tab', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('lettlist-profile-');
    final library = _ProfileScreenLibrary(File('${folder.path}/library.json'));
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Профиль'));
    await tester.pumpAndSettle();
    expect(find.text('ПРОФИЛЬ И СИНХРОНИЗАЦИЯ'), findsOneWidget);
    expect(find.text('Профиль'), findsNWidgets(2));
    expect(
      find.widgetWithText(FilledButton, 'Войти через LettID'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Войти через LettID'));
    await tester.pumpAndSettle();
    expect(find.text('Сканировать QR'), findsOneWidget);
    expect(find.text('Ввести 6-значный код'), findsOneWidget);
    expect(find.text('Логин и пароль'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  test('profile data and device ID survive a reload', () async {
    final folder = Directory.systemTemp.createTempSync(
      'lettlist-profile-store-',
    );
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
      find.text(
        'Добавьте первое дело и при необходимости назначьте напоминание.',
      ),
      findsOneWidget,
    );
    expect(find.text('Таймер'), findsNothing);
    await tester.tap(find.byTooltip('Добавить дело'));
    await tester.pumpAndSettle();
    expect(find.text('Назначить напоминание'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  for (final (width, themeId) in [
    (360.0, 'silver'),
    (412.0, 'material-light'),
  ]) {
    testWidgets('subpage header follows scroll at ${width.toInt()} dp', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final theme = themeById(themeId);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLettThemeData(theme),
          home: Scaffold(
            body: ScrolledHeaderColumn(
              header: (scrolled) => LettSubpageHeader(
                title: 'Профиль и синхронизация',
                scrolled: scrolled,
              ),
              body: Builder(
                builder: (context) => ListView(
                  padding: EdgeInsets.only(top: HeaderInset.of(context)),
                  children: List.generate(
                    20,
                    (index) => ListTile(title: Text('Строка $index')),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final header = find.byType(LettSubpageHeader);
      final pills = find.descendant(
        of: header,
        matching: find.byType(AnimatedContainer),
      );
      expect(
        tester
            .widgetList<AnimatedContainer>(pills)
            .map((pill) => (pill.decoration as BoxDecoration).color),
        everyElement(theme.ground),
      );
      expect(tester.getRect(find.byType(BackButton)).left, kPageGutter);
      expect(
        tester.widget<AnimatedContainer>(pills.last).padding?.horizontal,
        kTextInset * 2,
      );
      await tester.drag(find.byType(ListView), const Offset(0, -36));
      await tester.pumpAndSettle();
      final midColor = (tester.widget<AnimatedContainer>(pills.first).decoration
              as BoxDecoration)
          .color;
      expect(midColor, isNot(theme.ground));
      await tester.drag(find.byType(ListView), const Offset(0, -180));
      await tester.pumpAndSettle();
      final fullColor = (tester.widget<AnimatedContainer>(pills.first).decoration
              as BoxDecoration)
          .color;
      expect(midColor, isNot(fullColor));
      expect(
        tester
            .widgetList<AnimatedContainer>(pills)
            .map((pill) => (pill.decoration as BoxDecoration).color),
        everyElement(isNot(theme.ground)),
      );
      expect(
        tester.widget<AnimatedContainer>(pills.last).padding?.horizontal,
        greaterThan(24.0),
      );
      await tester.drag(find.byType(ListView), const Offset(0, 340));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<AnimatedContainer>(pills)
            .map((pill) => (pill.decoration as BoxDecoration).color),
        everyElement(theme.ground),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('task cover can be replaced and cleared', (tester) async {
    final library = MobileLibrary(File('unused.json'), persist: false);
    library.putTask({
      'Id': 'example',
      'Name': 'Пример дела',
      'CoverUrl': 'https://example.com/old.png',
    });
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Дела'));
    await tester.pumpAndSettle();

    final cover = find.widgetWithText(
      TextField,
      'Ссылка на обложку (необязательно)',
    );
    final save = find.widgetWithText(FilledButton, 'Сохранить');
    await tester.tap(find.text('Пример дела'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(cover).controller!.text,
      'https://example.com/old.png',
    );
    await tester.enterText(cover, 'file:///image.png');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      find.text('Введите ссылку на изображение с https:// или http://.'),
      findsOneWidget,
    );
    await tester.enterText(cover, 'https://example.com/new.png');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(library.tasks.single['CoverUrl'], 'https://example.com/new.png');

    await tester.tap(find.text('Пример дела'));
    await tester.pumpAndSettle();
    await tester.enterText(cover, '');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(library.tasks.single.containsKey('CoverUrl'), isFalse);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('statistics filter tasks and viewing history by period', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final folder = Directory.systemTemp.createTempSync('lettlist-stats-');
    final file = File('${folder.path}/library.json');
    final now = DateTime.now();
    int ago(int days) =>
        ticks(DateTime(now.year, now.month, now.day - days, 0, 1));
    file.writeAsStringSync(
      jsonEncode({
        'records': {
          for (final (id, age) in [('week', 2), ('month', 18), ('year', 65)])
            'task/$id': pack({
              'Id': id,
              'Name': id,
              'Done': true,
              'CompletedAt': ago(age),
            }),
          'task/undated': pack({
            'Id': 'undated',
            'Name': 'Без даты',
            'Done': true,
          }),
          for (final (id, age) in [('week', 2), ('month', 18), ('year', 65)])
            'event/$id': pack({
              'Id': id,
              'TitleName': id,
              'At': ago(age),
              'Action': 'watched',
              'Minutes': 23,
            }),
        },
      }),
    );
    final library = _ScreenLibrary(file);
    await tester.runAsync(library.load);
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Статистика'));
    await tester.pumpAndSettle();

    Finder metric(String label) =>
        find.ancestor(of: find.text(label), matching: find.byType(Card));
    void expectCount(String label, int count) => expect(
      find.descendant(of: metric(label), matching: find.text('$count')),
      findsOneWidget,
    );

    expectCount('Выполнено за период', 1);
    expectCount('Всего выполнено', 4);
    expectCount('Просмотрено серий', 1);
    expect(find.text('Выполнено без даты: 1.'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Месяц'));
    await tester.pumpAndSettle();
    expectCount('Выполнено за период', 2);
    expectCount('Просмотрено серий', 2);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Год'));
    await tester.pumpAndSettle();
    expectCount('Выполнено за период', 3);
    expectCount('Просмотрено серий', 3);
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

    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Темы'));
    await tester.pumpAndSettle();
    expect(find.text('Темы'), findsOneWidget);
    for (final preview in ['Серебро', 'Lettudio', 'Индиго', 'Сумерки']) {
      expect(find.text(preview), findsOneWidget);
    }
    expect(find.text('OLED'), findsNothing);

    await tester.tap(find.text('Индиго'));
    await tester.pumpAndSettle();
    expect(library.themeId, 'indigo');

    await tester.tap(find.text('Все темы'));
    await tester.pumpAndSettle();
    expect(find.text('OLED'), findsOneWidget);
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
    final themeScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(ThemesPage),
        matching: find.byType(Scrollable),
      ),
    );
    themeScroll.position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Свернуть'));
    await tester.pumpAndSettle();
    expect(find.text('Все темы'), findsOneWidget);
    expect(find.text('OLED'), findsNothing);
    expect(library.themeId, 'material-light');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  testWidgets(
    'floating continue card expands to reveal notes and sequel date',
    (tester) async {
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
      expect(
        (library.title('active')?['SequelDate'] as int? ?? 0),
        greaterThan(0),
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      library.dispose();
      folder.deleteSync(recursive: true);
    },
  );

  testWidgets('root tabs omit AppBar and subpages use floating pill headers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    final folder = Directory.systemTemp.createTempSync('lettlist-headers-');
    final file = File('${folder.path}/library.json');
    file.writeAsStringSync(
      '{"records":{"title/h1":"{\\"Id\\":\\"h1\\",\\"Name\\":\\"Тест без хедера\\",\\"Kind\\":\\"Аниме\\",\\"Episodes\\":[]}"}}',
    );
    final library = _ScreenLibrary(file);
    await tester.runAsync(library.load);
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();

    expect(find.byType(AppBar), findsNothing);
    expect(find.text('LettList'), findsNothing);
    for (final tabLabel in ['Дела', 'Статистика', 'Ещё', 'Очередь']) {
      await tester.tap(find.text(tabLabel));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.text('LettList'), findsNothing);
    }

    await tester.tap(find.text('Тест без хедера'));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(LettPageHeader), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    expect(find.text('Сервер'), findsNothing);
    for (final rowLabel in ['Профиль', 'Темы', 'Обновления']) {
      await tester.tap(find.text(rowLabel));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(LettPageHeader), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  testWidgets(
    'DesktopShell renders 3-tab rail, titlebar history, centered dialogs, and context menus',
    (tester) async {
      tester.view.physicalSize = const Size(1180, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final folder = Directory.systemTemp.createTempSync(
        'lettlist-desktop-shell-',
      );
      final file = File('${folder.path}/library.json');
      final library = _ScreenLibrary(file);
      await tester.runAsync(library.load);
      await tester.pumpWidget(LettListApp(library: library, forceDesktop: true));
      await tester.pumpAndSettle();

      // Desktop queue empty state replaces mobile bridge copy.
      expect(find.text('Перенеси свою очередь с компьютера'), findsNothing);
      expect(find.text('Подключить мост'), findsNothing);
      expect(find.text('Очередь пока пуста'), findsOneWidget);
      expect(find.text('Добавить тайтл'), findsNWidgets(2));

      // Rail shows 3 tabs only (no Настройки in rail).
      final railFinder = find.byKey(const Key('desktop-rail-panel'));
      expect(railFinder, findsOneWidget);
      expect(
        find.descendant(of: railFinder, matching: find.text('Очередь')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: railFinder, matching: find.text('Дела')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: railFinder, matching: find.text('Статистика')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: railFinder, matching: find.text('Настройки')),
        findsNothing,
      );

      // Tapping Войти через LettID on desktop opens centered Dialog (not BottomSheet).
      await tester.tap(find.text('Войти через LettID'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.byTooltip('Закрыть').last);
      await tester.pumpAndSettle();

      // Titlebar LettID pill exists with explicit surface background and edge border.
      final pillFinder = find.byKey(const Key('desktop-lettid-pill'));
      expect(pillFinder, findsOneWidget);
      final pillMaterial = tester.widget<Material>(pillFinder);
      expect((pillMaterial.shape as StadiumBorder).side.width, greaterThan(0));

      // Open LettID popover and verify no "ПРОФИЛЬ И СИНХРОНИЗАЦИЯ" heading.
      await tester.tap(pillFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('desktop-lettid-popover')), findsOneWidget);
      expect(find.text('ПРОФИЛЬ И СИНХРОНИЗАЦИЯ'), findsNothing);
      expect(find.text('Аккаунт LettID'), findsOneWidget);

      // Open Window menu via hamburger button, verify no "Аккаунт LettID", navigate to Настройки, then Back.
      await tester.tap(find.byTooltip('Меню'));
      await tester.pumpAndSettle();
      final menuFinder = find.byKey(const Key('desktop-window-menu'));
      expect(menuFinder, findsOneWidget);
      expect(
        find.descendant(
          of: menuFinder,
          matching: find.text('Аккаунт LettID'),
        ),
        findsNothing,
      );
      expect(find.text('Поверх окон'), findsOneWidget);
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(find.text('ЛЕВОЕ МЕНЮ'), findsOneWidget);
      expect(find.text('ПАПКА ДАННЫХ'), findsOneWidget);
      // ProfileSection is intentionally omitted from desktop Settings.
      expect(find.text('Войти через LettID'), findsNothing);

      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text('Очередь просмотра'), findsOneWidget);

      // Queue '...' button has no Settings entry.
      await tester.tap(find.byTooltip('Дополнительно'));
      await tester.pumpAndSettle();
      expect(find.text('Синхронизировать сейчас'), findsOneWidget);
      expect(find.text('Открыть папку данных'), findsOneWidget);
      expect(find.text('Настройки'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Switch rail tabs across Дела (verify banner + subtask tree) -> Статистика -> Очередь.
      library.putTask({
        'Id': 'desk-task-1',
        'Name': 'Дело с баннером',
        'Done': false,
        'CoverUrl': 'https://example.com/banner.png',
      });
      await tester.tap(
        find.descendant(of: railFinder, matching: find.text('Дела')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Добавить дело'), findsOneWidget);
      expect(find.byType(TaskBannerImage), findsOneWidget);
      await tester.tap(find.byTooltip('Добавить подзадачу'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Подзадача 1');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Подзадача 1'), findsOneWidget);
      expect(find.text('0 / 1'), findsOneWidget);

      await tester.tap(
        find.descendant(of: railFinder, matching: find.text('Статистика')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Месяц'));
      await tester.pumpAndSettle();
      // Both Статистика charts render 30 consecutive daily bars (2 x 30 tooltips).
      expect(
        find.byWidgetPredicate(
          (w) => w is Tooltip && (w.message?.contains(': ') ?? false),
        ),
        findsNWidgets(60),
      );
      await tester.tap(
        find.descendant(of: railFinder, matching: find.text('Очередь')),
      );
      await tester.pumpAndSettle();

      // Frosted filter dropdown replaces Material PopupMenuItem.
      await tester.tap(find.text('Все статусы'));
      await tester.pumpAndSettle();
      expect(find.byType(FrostedSurface), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Add a watching title so Continue dock renders centered over the 1180px window.
      library.putTitle({
        ...newTitle('Тестовый тайтл'),
        'Id': 'desktop-t1',
        'Kind': 'Аниме',
        'Year': '2026',
      });
      library.setStatus('desktop-t1', 'watching');
      await tester.pumpAndSettle();

      expect(tester.getCenter(find.text('Продолжить')).dx, greaterThan(450));
      expect(find.text('Тестовый тайтл'), findsNWidgets(2));

      final titleRowText = find.text('Тестовый тайтл').first;
      // Right-click opens frosted context menu.
      await tester.tapAt(
        tester.getCenter(titleRowText),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Редактировать тайтл'), findsOneWidget);
      expect(find.text('Удалить из очереди'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Single tap selects without navigating; double tap opens TitlePage.
      await tester.tap(titleRowText);
      await tester.pumpAndSettle();
      expect(find.text('Очередь просмотра'), findsOneWidget);

      final center = tester.getCenter(titleRowText);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(find.text('Найти в каталоге'), findsOneWidget);
      expect(find.byType(LettPageHeader), findsNothing);
      final themeData = Theme.of(tester.element(find.text('Найти в каталоге')));
      expect(themeData.tooltipTheme.decoration, isNotNull);
      expect(themeData.sliderTheme.tickMarkShape, SliderTickMarkShape.noTickMark);
      final ratingField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '0.0–10',
      );
      expect(ratingField, findsOneWidget);
      await tester.enterText(ratingField, '8.5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      // Draft guard: library is NOT mutated until "Сохранить" is tapped.
      expect(library.titleRating(library.title('desktop-t1')!), isNull);
      expect(find.text('Изменено'), findsOneWidget);
      expect(find.text('★ 8.5 / 10'), findsOneWidget);
      await tester.tap(find.text('Отменить'));
      await tester.pumpAndSettle();
      expect(library.titleRating(library.title('desktop-t1')!), isNull);
      expect(find.text('Не оценено'), findsOneWidget);

      await tester.enterText(ratingField, '8.5');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
      await tester.pumpAndSettle();
      expect(library.titleRating(library.title('desktop-t1')!), 8.5);
      expect(find.text('Изменено'), findsNothing);

      await tester.tap(find.text('Оценка по 6 критериям'));
      await tester.pumpAndSettle();
      expect(find.text('Сюжет'), findsOneWidget);
      expect(find.text('Темп'), findsOneWidget);
      expect(find.text('Идея'), findsOneWidget);
      await tester.tap(find.byType(Slider).at(1));
      await tester.pumpAndSettle();
      expect(find.text('Изменено'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
      await tester.pumpAndSettle();
      expect(
        library.titleRatingCriteria(library.title('desktop-t1')!)['plot'],
        isNotNull,
      );
      expect(find.text('Критерии оценки · 1 из 6'), findsOneWidget);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text('Очередь просмотра'), findsOneWidget);
      expect(find.text('Мои тайтлы'), findsNothing);

      // No duplicate explicit "Просмотренный" button in desktop Queue header.
      expect(find.text('Просмотренный'), findsNothing);
      library.lookupMetadataOverride = (name, kind) async => (
        name: name,
        year: '2021',
        poster: null,
        catalogUrl: 'https://shikimori.io/animes/12345',
        catalogId: 12345,
        episodes: 12,
        durationMinutes: 24,
        source: 'Shikimori',
      );
      await tester.tap(find.byTooltip('Дополнительно'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Добавить просмотренный'));
      await tester.pumpAndSettle();
      expect(find.text('Просмотренный тайтл'), findsOneWidget);
      final nameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Название тайтла',
      );
      final dateField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            w.decoration?.hintText == '15.12.2026 или до марта 2019',
      );
      final sheetRatingField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Например 8.5',
      );
      final episodesField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Например 12',
      );
      final minutesField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Например 288',
      );
      final collectionField = find.byWidgetPredicate(
        (w) =>
            w is TextField && w.decoration?.hintText == 'Например: очередь',
      );
      expect(
        tester.widget<TextField>(collectionField).controller!.text,
        'просмотренное',
      );
      await tester.enterText(nameField, 'Прошлый тайтл');
      await tester.tap(find.text('Заполнить автоматически'));
      await tester.pumpAndSettle();
      expect(
        find.text('Найдено (Shikimori): Прошлый тайтл · 12 сер. · 288 мин'),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(episodesField).controller!.text, '12');
      expect(tester.widget<TextField>(minutesField).controller!.text, '288');
      await tester.enterText(dateField, '12.05.2021');
      await tester.enterText(sheetRatingField, '8.7');
      await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
      await tester.pumpAndSettle();
      final added = library.titles.firstWhere(
        (t) => t['Name'] == 'Прошлый тайтл',
      );
      expect(library.status(added['Id'] as String), 'done');
      expect(added['Collection'], 'просмотренное');
      expect(added['WatchedDate'], '12.05.2021');
      expect(added['Rating'], 8.7);
      expect(added['CatalogUrl'], 'https://shikimori.io/animes/12345');
      expect(library.episodes(added).length, 12);
      expect(library.seen(added), 12);

      // Switch status filter to "Просмотрено" and verify sort & duration filters appear.
      library.putTitleWithStatus({
        ...newTitle('Короткий сериал'),
        'Id': 'done-short',
        'Kind': 'Аниме',
        'WatchedDate': '01.02.2025',
        'Rating': 9.2,
        'Episodes': [
          for (var i = 1; i <= 12; i++)
            {'Key': 's1:$i', 'Season': 1, 'Number': i, 'Minutes': 24},
        ],
      }, 'done');
      library.putTitleWithStatus({
        ...newTitle('Полнометражка тест'),
        'Id': 'done-movie',
        'Kind': 'Фильм',
        'WatchedDate': '01.03.2026',
        'Rating': 7.5,
      }, 'done');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Все статусы'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Просмотрено').last);
      await tester.pumpAndSettle();
      expect(find.text('По порядку'), findsOneWidget);
      expect(find.text('Любая длит.'), findsOneWidget);
      expect(find.text('Короткий сериал'), findsOneWidget);
      expect(find.text('Полнометражка тест'), findsOneWidget);

      await tester.tap(find.text('Любая длит.'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Фильм (1 эп.)').last);
      await tester.pumpAndSettle();
      expect(find.text('Полнометражка тест'), findsOneWidget);
      expect(find.text('Короткий сериал'), findsNothing);

      await tester.tap(find.text('Фильм (1 эп.)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('До 13 серий').last);
      await tester.pumpAndSettle();
      expect(find.text('Короткий сериал'), findsOneWidget);
      expect(find.text('Полнометражка тест'), findsNothing);

      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      library.dispose();
      folder.deleteSync(recursive: true);
    },
  );

  testWidgets(
    'Mobile 360dp layout handles Done filters and expandable 6-criteria rating guard without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final folder = Directory.systemTemp.createTempSync(
        'lettlist-mobile-guard-',
      );
      final file = File('${folder.path}/library.json');
      final library = _ScreenLibrary(file);
      await tester.runAsync(library.load);
      library.putTitleWithStatus({
        ...newTitle('Мобильный тайтл'),
        'Id': 'mob-1',
        'Kind': 'Аниме',
        'WatchedDate': '15.12.2026',
        'Rating': 8.2,
      }, 'done');

      await tester.pumpWidget(LettListApp(library: library, forceDesktop: false));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Просмотрено').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Просмотрено').first);
      await tester.pumpAndSettle();
      expect(find.text('По порядку'), findsOneWidget);
      expect(find.text('Любая длит.'), findsOneWidget);
      expect(find.text('Мобильный тайтл'), findsOneWidget);

      await tester.tap(find.text('Мобильный тайтл'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Оценка по 6 критериям'));
      await tester.tap(find.text('Оценка по 6 критериям'));
      await tester.pumpAndSettle();
      expect(find.text('Сюжет'), findsOneWidget);
      await tester.ensureVisible(find.byType(Slider).at(1));
      await tester.tap(find.byType(Slider).at(1));
      await tester.pumpAndSettle();
      expect(find.text('Изменено'), findsOneWidget);
      expect(find.text('Отменить'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Сохранить'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
      await tester.pumpAndSettle();
      expect(
        library.titleRatingCriteria(library.title('mob-1')!)['plot'],
        isNotNull,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      library.dispose();
      folder.deleteSync(recursive: true);
    },
  );

  testWidgets(
    'English localization switches Settings, DesktopShell, and TitlePage UI cleanly',
    (tester) async {
      addTearDown(() => LettL10n.setLanguageMode('ru'));
      tester.view.physicalSize = const Size(1180, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final folder = Directory.systemTemp.createTempSync('lettlist-l10n-en-');
      final file = File('${folder.path}/library.json');
      final library = _ScreenLibrary(file);
      await tester.runAsync(library.load);
      library.putTitle({
        ...newTitle('English Title Test'),
        'Id': 'en-t1',
        'Kind': 'Аниме',
      });

      await tester.pumpWidget(LettListApp(library: library, forceDesktop: true));
      await tester.pumpAndSettle();

      // Open Settings via window menu and switch language to English.
      await tester.tap(find.byTooltip('Меню'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('English'));
      expect(find.text('ЯЗЫК'), findsOneWidget);
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('LANGUAGE'), findsOneWidget);
      expect(find.text('Queue'), findsOneWidget);
      expect(find.text('Tasks'), findsOneWidget);
      expect(find.text('Statistics'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Watch Queue'), findsOneWidget);
      expect(find.text('Add title'), findsOneWidget);

      // Double-click title row and verify English rating criteria & Save/Cancel guard.
      await tester.tap(find.text('English Title Test'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('English Title Test'));
      await tester.pumpAndSettle();
      expect(find.text('Rating'), findsOneWidget);
      expect(find.text('Rate by 6 criteria'), findsOneWidget);
      await tester.tap(find.text('Rate by 6 criteria'));
      await tester.pumpAndSettle();
      expect(find.text('Plot'), findsOneWidget);
      await tester.tap(find.byType(Slider).at(1));
      await tester.pumpAndSettle();
      expect(find.text('Modified'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(
        library.titleRatingCriteria(library.title('en-t1')!)['plot'],
        isNotNull,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      library.dispose();
      folder.deleteSync(recursive: true);
    },
  );

  testWidgets(
    'mobile tabs use floating scroll headers and edge-to-edge horizontal queue filters',
    (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final folder = Directory.systemTemp.createTempSync(
        'lettlist-mobile-headers-',
      );
      final file = File('${folder.path}/library.json');
      final library = _ScreenLibrary(file);
      await tester.runAsync(library.load);
      for (var i = 1; i <= 14; i++) {
        library.putTitle({
          ...newTitle('Аниме $i'),
          'Id': 'mob-scroll-$i',
          'Kind': 'Аниме',
        });
      }
      library.putTask({'Id': 'mob-task-1', 'Name': 'Задача для проверки'});

      await tester.pumpWidget(LettListApp(library: library, forceDesktop: false));
      await tester.pumpAndSettle();

      final ground = themeById(library.themeId).ground;
      final headerFinder = find.byType(LettSubpageHeader);
      final pillsFinder = find.descendant(
        of: headerFinder,
        matching: find.byType(AnimatedContainer),
      );

      void expectHeaderAtRest() {
        expect(headerFinder, findsOneWidget);
        expect(
          find.descendant(of: headerFinder, matching: find.byType(BackButton)),
          findsNothing,
        );
        final pills = tester.widgetList<AnimatedContainer>(pillsFinder);
        expect(pills, isNotEmpty);
        for (final widget in pills) {
          expect((widget.decoration as BoxDecoration?)?.color, ground);
        }
      }

      expect(find.byType(ScrolledHeaderColumn), findsOneWidget);
      expectHeaderAtRest();
      final titlePillFinder = find.ancestor(
        of: find.descendant(
          of: headerFinder,
          matching: find.text('Очередь просмотра'),
        ),
        matching: find.byType(AnimatedContainer),
      );
      expect(
        tester.widget<AnimatedContainer>(titlePillFinder).padding?.horizontal,
        kTextInset * 2,
      );

      final horizontalScrolls = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      );
      final scrollCount = horizontalScrolls.evaluate().length;
      expect(scrollCount, greaterThanOrEqualTo(2));
      for (var i = 0; i < scrollCount; i++) {
        final rect = tester.getRect(horizontalScrolls.at(i));
        expect(rect.left, 0);
        expect(rect.right, 360);
      }

      await tester.ensureVisible(find.text('Просмотрено').first);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('Просмотрено').first).right,
        lessThanOrEqualTo(360),
      );

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
      await tester.pumpAndSettle();
      final scrolledPills = tester.widgetList<AnimatedContainer>(pillsFinder);
      expect(scrolledPills, isNotEmpty);
      for (final widget in scrolledPills) {
        expect((widget.decoration as BoxDecoration?)?.color, isNot(ground));
      }
      expect(
        tester.widget<AnimatedContainer>(titlePillFinder).padding?.horizontal,
        greaterThan(24.0),
      );

      for (final label in const ['Дела', 'Статистика', 'Ещё']) {
        await tester.tap(
          find.descendant(
            of: find.byType(LettListTabs),
            matching: find.text(label),
          ),
        );
        await tester.pumpAndSettle();
        expectHeaderAtRest();
      }

      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      library.dispose();
      folder.deleteSync(recursive: true);
    },
  );

  testWidgets(
    'Ukrainian localization switches Settings and DesktopShell UI cleanly',
    (tester) async {
      addTearDown(() => LettL10n.setLanguageMode('ru'));
      tester.view.physicalSize = const Size(1180, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final folder = Directory.systemTemp.createTempSync('lettlist-l10n-uk-');
      final file = File('${folder.path}/library.json');
      final library = _ScreenLibrary(file);
      await tester.runAsync(library.load);
      library.putTitle({
        ...newTitle('Тест української'),
        'Id': 'uk-t1',
        'Kind': 'Аниме',
      });

      await tester.pumpWidget(LettListApp(library: library, forceDesktop: true));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Меню'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Українська'));
      await tester.tap(find.text('Українська'));
      await tester.pumpAndSettle();

      expect(find.text('Налаштування'), findsOneWidget);
      expect(find.text('МОВА'), findsOneWidget);
      expect(find.text('Черга'), findsOneWidget);
      expect(find.text('Справи'), findsOneWidget);
      expect(find.text('Статистика'), findsOneWidget);

      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text('Черга перегляду'), findsOneWidget);
      expect(find.text('Додати тайтл'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      library.dispose();
      folder.deleteSync(recursive: true);
    },
  );

  testWidgets('desktop LettID pill opens the sign-in forms', (tester) async {
    tester.view.physicalSize = const Size(1180, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final folder = Directory.systemTemp.createTempSync(
      'lettlist-desktop-login-',
    );
    final library = _ScreenLibrary(File('${folder.path}/library.json'));
    await tester.runAsync(library.load);
    await tester.pumpWidget(LettListApp(library: library, forceDesktop: true));
    await tester.pumpAndSettle();
    for (final option in ['Логин и пароль', 'Ввести 6-значный код']) {
      await tester.tap(find.byKey(const Key('desktop-lettid-pill')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Войти через LettID').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget, reason: option);
      expect(find.byType(TextField), findsWidgets, reason: option);
      await tester.tap(find.byTooltip('Закрыть').last);
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    library.dispose();
    folder.deleteSync(recursive: true);
  });
}
