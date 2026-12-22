import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:lettlist/ui_parts.dart';
import 'package:material_ui/material_ui.dart';

Fields _title(String id, String name, {String? collection}) => {
  'Id': id,
  'Name': name,
  'Kind': 'Аниме',
  'Collection': ?collection,
  'Episodes': [
    for (var n = 1; n <= 3; n++)
      {'Key': 's1e$n', 'Season': 1, 'Number': n, 'Minutes': 24},
  ],
};

void main() {
  testWidgets('title page moves a title into a collection', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = MobileLibrary(File('unused.json'), persist: false);
    library.putTitleWithStatus(_title('a', 'Alpha'), 'planned');
    library.putTitleWithStatus(
      _title('b', 'Beta', collection: 'Зима'),
      'planned',
    );
    await tester.pumpWidget(
      MaterialApp(home: TitlePage(library: library, id: 'a')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('title-collection-button')));
    await tester.pumpAndSettle();
    expect(find.text('Без подборки'), findsOneWidget);
    await tester.tap(find.text('Зима').last);
    await tester.pumpAndSettle();
    expect(library.title('a')!['Collection'], 'Зима');

    await tester.tap(find.byKey(const ValueKey('title-collection-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Без подборки'));
    await tester.pumpAndSettle();
    expect(library.title('a')!['Collection'], isNull);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('queue filter shows only titles without a collection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = MobileLibrary(File('unused.json'), persist: false);
    library.putTitleWithStatus(_title('a', 'Alpha'), 'planned');
    library.putTitleWithStatus(
      _title('b', 'Beta', collection: 'Зима'),
      'planned',
    );
    await tester.pumpWidget(LettListApp(library: library, forceDesktop: true));
    await tester.pumpAndSettle();
    expect(find.text('Beta'), findsOneWidget);
    await tester.tap(find.text('Все подборки'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Без подборки').last);
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });

  testWidgets('desktop notes sit right under the sequel block', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = MobileLibrary(File('unused.json'), persist: false);
    library.putTitleWithStatus(_title('a', 'Alpha'), 'planned');
    await tester.pumpWidget(
      MaterialApp(
        home: DesktopScope(
          enabled: true,
          child: TitlePage(library: library, id: 'a'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final sequel = find.text('Продолжение будет');
    final notes = find.text('Заметки');
    Finder card(Finder of) =>
        find.ancestor(of: of, matching: find.byType(Card)).first;
    expect(tester.element(card(sequel)), tester.element(card(notes)));
    final before = tester.getRect(card(sequel));
    final notesTop = tester.getTopLeft(notes).dy;

    // Раскрытая оценка не меняет соседнюю колонку.
    final episodesTop = tester.getTopLeft(find.text('Эпизоды')).dy;
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('Сюжет'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Эпизоды')).dy, greaterThan(episodesTop));
    expect(tester.getRect(card(sequel)), before);
    expect(tester.getTopLeft(notes).dy, notesTop);
    expect(tester.takeException(), isNull);
  });
}
