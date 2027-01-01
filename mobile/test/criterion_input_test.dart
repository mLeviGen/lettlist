import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:lettlist/ui_parts.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final (name, size, desktop) in [
    ('phone', const Size(360, 780), false),
    ('desktop', const Size(1280, 900), true),
  ]) {
    testWidgets('criterion accepts both typed value and slider on $name', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final library = MobileLibrary(File('unused.json'), persist: false);
      library.putTitleWithStatus({...newTitle('Тайтл'), 'Id': 'a'}, 'done');
      await tester.pumpWidget(
        MaterialApp(
          home: DesktopScope(
            enabled: desktop,
            child: TitlePage(library: library, id: 'a'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Оценка по 6 критериям'));
      await tester.tap(find.text('Оценка по 6 критериям'));
      await tester.pumpAndSettle();

      Finder field(String key) => find.descendant(
        of: find.byKey(ValueKey('criterion-$key')),
        matching: find.byType(TextField),
      );
      String text(String key) =>
          tester.widget<TextField>(field(key)).controller!.text;
      Slider slider(int i) =>
          tester.widgetList<Slider>(find.byType(Slider)).elementAt(i);
      Fields title() => library.title('a')!;

      // Запятая и недописанное число не сбиваются, ползунок идёт следом.
      await tester.ensureVisible(field('plot'));
      await tester.enterText(field('plot'), '7,');
      await tester.pump();
      expect(text('plot'), '7,');
      await tester.enterText(field('plot'), '7,3');
      await tester.pump();
      expect(slider(1).value, 7.3);
      expect(find.text('★ 7.3 / 10'), findsOneWidget);

      // Буквы и второй знак после запятой не вводятся.
      await tester.enterText(field('plot'), '7,35');
      await tester.enterText(field('plot'), 'abc');
      await tester.pump();
      expect(text('plot'), '7,3');

      // Больше 10 становится 10 после выхода из поля.
      await tester.ensureVisible(field('idea'));
      await tester.enterText(field('idea'), '15');
      await tester.pump();
      await tester.showKeyboard(field('plot'));
      await tester.pump();
      expect(text('idea'), '10');
      expect(text('plot'), '7.3');

      // Ползунок меняет число даже в активном поле.
      slider(1).onChanged!(4);
      await tester.pump();
      expect(text('plot'), '4');
      expect(library.titleRating(title()), isNull);

      final save = find.widgetWithText(FilledButton, 'Сохранить');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pump();
      expect(library.titleRatingCriteria(title()), {'plot': 4.0, 'idea': 10.0});
      expect(library.titleRating(title()), 7.0);

      // Пустое поле убирает пункт, «Отменить» возвращает сохранённое.
      await tester.ensureVisible(field('idea'));
      await tester.enterText(field('idea'), '');
      await tester.pump();
      expect(find.text('★ 4 / 10'), findsOneWidget);
      await tester.ensureVisible(find.text('Отменить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отменить'));
      await tester.pump();
      expect(text('idea'), '10');
      expect(find.text('★ 7 / 10'), findsOneWidget);

      // Первый тап выделяет число целиком, чтобы сразу печатать новое.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.ensureVisible(field('idea'));
      await tester.tap(field('idea'));
      await tester.pump();
      final selection = tester
          .widget<TextField>(field('idea'))
          .controller!
          .selection;
      expect((selection.start, selection.end), (0, 2));
      expect(tester.takeException(), isNull);

      await tester.pumpAndSettle(const Duration(seconds: 5));
      await tester.pumpWidget(const SizedBox());
      library.dispose();
    });
  }
}
