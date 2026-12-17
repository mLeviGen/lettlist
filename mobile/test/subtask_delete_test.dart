import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('single subtask can be deleted from the task tree', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = MobileLibrary(File('unused.json'), persist: false);
    library.putTask({'Id': 't1', 'Name': 'Ремонт'});
    library.addSubtask('t1', name: 'Купить краску');
    library.addSubtask('t1', name: 'Покрасить');
    final first = library.subtasksOf(library.task('t1')!).first['Id'] as String;
    library.addSubtask('t1', parentSubtaskId: first, name: 'Выбрать цвет');

    await tester.pumpWidget(LettListApp(library: library, forceDesktop: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Дела').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Показать подзадачи').first);
    await tester.pumpAndSettle();
    // Пока палец держит подпункт, строка подсвечивается.
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Покрасить')),
    );
    await tester.pump(const Duration(milliseconds: 250));
    final fill = tester.widget<AnimatedContainer>(
      find
          .ancestor(
            of: find.text('Покрасить'),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    expect(
      (fill.decoration! as BoxDecoration).color,
      isNot(Colors.transparent),
    );
    await hold.cancel();
    await tester.pumpAndSettle();
    final second = library.subtasksOf(library.task('t1')!)[1]['Id'] as String;
    await tester.tap(find.byKey(ValueKey('subtask-delete-$second')));
    await tester.pumpAndSettle();
    expect(
      library.subtasksOf(library.task('t1')!).map((n) => n['Name']),
      ['Купить краску'],
    );

    // У пункта с вложенными сначала спрашиваем подтверждение.
    await tester.tap(find.byKey(ValueKey('subtask-delete-$first')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить').last);
    await tester.pumpAndSettle();
    expect(library.subtasksOf(library.task('t1')!), isEmpty);
    await tester.pumpWidget(const SizedBox());
    library.dispose();
  });
}
