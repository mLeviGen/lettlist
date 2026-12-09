import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:material_ui/material_ui.dart';

class _ScreenLibrary extends MobileLibrary {
  _ScreenLibrary(super.file);

  @override
  void opened(Fields title) {}
}

void main() {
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
}
