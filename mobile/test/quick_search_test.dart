import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:lettlist/haptics.dart';
import 'package:lettlist/quick_search.dart';
import 'package:material_ui/material_ui.dart';

Fields _title(String id, String name, int count, {int minutes = 24}) => {
  'Id': id,
  'Name': name,
  'Kind': 'Сериал',
  'Episodes': [
    for (var n = 1; n <= count; n++)
      {'Key': 's1e$n', 'Season': 1, 'Number': n, 'Minutes': minutes},
  ],
};

MobileLibrary _library() {
  final library = MobileLibrary(File('unused.json'), persist: false);
  final a = _title('a', 'Ёлочка и друзья', 4);
  library.putTitleWithStatus(a, 'watching');
  library.mark(a, (a['Episodes'] as List).first as Fields, true);
  library.putTitleWithStatus(_title('b', 'Frieren', 2, minutes: 0), 'planned');
  library.putTitleWithStatus(_title('c', 'Старое', 3), 'done');
  library.putTask({'Id': 't1', 'Name': 'Купить ёлку'});
  return library;
}

void main() {
  test('queue stats count only watching and planned titles', () {
    final library = _library();
    final stats = QueueStats.of(library);
    expect(stats.watching, 1);
    expect(stats.planned, 1);
    expect(stats.episodesLeft, 3 + 2);
    // У Frieren нет длительности — оценка по 24 мин, время помечено как примерное.
    expect(stats.minutesLeft, 3 * 24 + 2 * 24);
    expect(stats.minutesEstimated, isTrue);
    expect(stats.items.first.title['Id'], 'a');
    library.dispose();
  });

  test('quick search matches titles and tasks, ё = е', () {
    final library = _library();
    final hits = quickSearch(library, 'елк');
    expect(hits.map((h) => h.kind), contains(QuickSearchKind.task));
    expect(quickSearch(library, 'фри'), isEmpty);
    expect(quickSearch(library, 'frie').single.item['Id'], 'b');
    expect(quickSearch(library, 'ёлочка').first.item['Id'], 'a');
    library.dispose();
  });

  testWidgets('mobile queue shows summary and quick search opens a title', (
    tester,
  ) async {
    final library = _library();
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();
    expect(find.byType(QueueSummaryBar), findsOneWidget);
    expect(find.textContaining('осталось 5 серий'), findsOneWidget);

    await tester.tap(find.byTooltip('Быстрый поиск'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'frie');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(TitlePage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('desktop Ctrl+K opens quick search and finds a task', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = _library();
    await tester.pumpWidget(LettListApp(library: library, forceDesktop: true));
    await tester.pumpAndSettle();
    expect(find.byType(QueueSummaryBar), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'ёлк');
    await tester.pumpAndSettle();
    expect(find.text('Купить ёлку'), findsWidgets);
    await tester.tap(find.text('Купить ёлку').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Сохранить'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('language sheet changes vibration level', (tester) async {
    final library = _library();
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Язык и вибро'));
    await tester.pumpAndSettle();
    expect(find.text('Вибрация'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vibration-strong')));
    await tester.pumpAndSettle();
    expect(library.vibration, 'strong');
    expect(LettHaptics.level, 'strong');
    await tester.tap(find.byKey(const ValueKey('vibration-off')));
    await tester.pumpAndSettle();
    expect(LettHaptics.level, 'off');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('continue panel expands with rating stars and no notes label', (
    tester,
  ) async {
    final library = _library();
    await tester.pumpWidget(LettListApp(library: library));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('continue-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('Заметки'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('continue-star-7')));
    await tester.pumpAndSettle();
    expect(library.titleRating(library.title('a')!), 7);
    await tester.tap(find.byKey(const ValueKey('continue-star-7')));
    await tester.pumpAndSettle();
    expect(library.titleRating(library.title('a')!), isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });
}
