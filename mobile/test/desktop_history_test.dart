import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:material_ui/material_ui.dart';

Future<MobileLibrary> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final library = MobileLibrary(File('unused.json'), persist: false);
  library.putTitleWithStatus({
    'Id': 'a',
    'Name': 'Frieren',
    'Kind': 'Сериал',
    'Episodes': [
      {'Key': 's1e1', 'Season': 1, 'Number': 1, 'Minutes': 24},
    ],
  }, 'watching');
  await tester.pumpWidget(LettListApp(library: library, forceDesktop: true));
  await tester.pumpAndSettle();
  return library;
}

bool _enabled(WidgetTester tester, String tooltip) {
  final inkWell = find.descendant(
    of: find.byTooltip(tooltip),
    matching: find.byType(InkWell),
  );
  return tester.widget<InkWell>(inkWell.first).onTap != null;
}

Future<void> _press(WidgetTester tester, String tooltip) async {
  await tester.tap(find.byTooltip(tooltip).first);
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, String name) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(const Key('desktop-rail-panel')),
      matching: find.text(name),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTitle(WidgetTester tester) async {
  await tester.tap(find.text('Продолжить'));
  await tester.pumpAndSettle();
  expect(find.byType(TitlePage), findsOneWidget);
}

Future<void> _close(WidgetTester tester, MobileLibrary library) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  library.dispose();
}

void main() {
  testWidgets('forward reopens the title closed with back', (tester) async {
    final library = await _open(tester);
    expect(_enabled(tester, 'Вперёд'), isFalse);
    await _openTitle(tester);
    expect(_enabled(tester, 'Вперёд'), isFalse);

    for (var i = 0; i < 2; i++) {
      await _press(tester, 'Назад');
      expect(find.byType(TitlePage), findsNothing);
      expect(_enabled(tester, 'Вперёд'), isTrue);
      await _press(tester, 'Вперёд');
      expect(find.byType(TitlePage), findsOneWidget);
      expect(_enabled(tester, 'Вперёд'), isFalse);
    }

    // The keyboard goes the same way.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TitlePage), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(find.byType(TitlePage), findsOneWidget);
    await _close(tester, library);
  });

  testWidgets('forward walks through tabs and a page in order', (tester) async {
    final library = await _open(tester);
    await _tab(tester, 'Дела');
    await _tab(tester, 'Очередь');
    await _openTitle(tester);
    await _press(tester, 'Назад');
    await _press(tester, 'Назад');
    expect(find.text('Добавить дело'), findsOneWidget);
    await _press(tester, 'Вперёд');
    expect(find.text('Очередь просмотра'), findsOneWidget);
    expect(find.byType(TitlePage), findsNothing);
    await _press(tester, 'Вперёд');
    expect(find.byType(TitlePage), findsOneWidget);
    expect(_enabled(tester, 'Вперёд'), isFalse);
    await _close(tester, library);
  });

  testWidgets('a new tab drops the forward history', (tester) async {
    final library = await _open(tester);
    await _openTitle(tester);
    await _press(tester, 'Назад');
    await _tab(tester, 'Дела');
    expect(_enabled(tester, 'Вперёд'), isFalse);

    // Leaving a tab with a page open must not offer that page elsewhere.
    await _tab(tester, 'Очередь');
    await _openTitle(tester);
    await _tab(tester, 'Дела');
    expect(_enabled(tester, 'Вперёд'), isFalse);
    await _close(tester, library);
  });

  testWidgets('a deleted title cannot be reopened', (tester) async {
    final library = await _open(tester);
    await _openTitle(tester);
    await _press(tester, 'Назад');
    expect(_enabled(tester, 'Вперёд'), isTrue);
    library.removeTitle('a');
    await tester.pumpAndSettle();
    expect(_enabled(tester, 'Вперёд'), isFalse);
    await _close(tester, library);
  });
}
