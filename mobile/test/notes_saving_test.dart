import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:material_ui/material_ui.dart';

MobileLibrary _library() => MobileLibrary(File('unused.json'), persist: false)
  ..putTitleWithStatus({
    'Id': 'a',
    'Name': 'Alpha',
    'Kind': 'Аниме',
    'Episodes': <Object?>[],
  }, 'watching');

final _field = find.widgetWithText(TextField, 'Заметки к тайтлу…');

/// Печатает с паузами по секунде и возвращает, сколько раз изменился список.
Future<int> _type(WidgetTester tester, MobileLibrary library) async {
  var changes = 0;
  void count() => changes++;
  library.addListener(count);
  for (final text in ['с', 'см', 'смо', 'смот', 'смотр']) {
    await tester.enterText(_field, text);
    await tester.pump(const Duration(seconds: 1));
  }
  library.removeListener(count);
  return changes;
}

void main() {
  Future<MobileLibrary> openPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = _library();
    await tester.pumpWidget(
      MaterialApp(home: TitlePage(library: library, id: 'a')),
    );
    await tester.pumpAndSettle();
    return library;
  }

  testWidgets('набор заметки не сохраняет, потеря фокуса сохраняет', (
    tester,
  ) async {
    final library = await openPage(tester);
    expect(await _type(tester, library), 0);
    expect(library.title('a')!['Notes'], isNull);
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(library.title('a')!['Notes'], 'смотр');
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('закрытие карточки сохраняет последний текст', (tester) async {
    final library = await openPage(tester);
    await _type(tester, library);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(library.title('a')!['Notes'], 'смотр');
    expect(tester.takeException(), isNull);
    library.dispose();
  });

  testWidgets('выход и уход в фон сохраняют последний текст', (tester) async {
    final library = await openPage(tester);
    await _type(tester, library);
    await library.flush();
    expect(library.title('a')!['Notes'], 'смотр');
    await tester.enterText(_field, 'смотреть');
    library.active(false);
    expect(library.title('a')!['Notes'], 'смотреть');
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('долгая пауза сохраняет один раз', (tester) async {
    final library = await openPage(tester);
    await _type(tester, library);
    await tester.pump(const Duration(seconds: 10));
    expect(library.title('a')!['Notes'], 'смотр');
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('нижняя панель сохраняет заметку при сворачивании', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = _library();
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('continue-toggle'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(await _type(tester, library), 0);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(library.title('a')!['Notes'], 'смотр');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'ещё');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(library.title('a')!['Notes'], 'ещё');
    expect(tester.takeException(), isNull);
    library.dispose();
  });
}
