import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:lettlist/themes.dart';
import 'package:lettlist/ui_parts.dart';
import 'package:material_ui/material_ui.dart';

const _link = 'https://example.com/title.html';

Future<void> _pump(WidgetTester tester, Widget Function(BuildContext) home) async {
  tester.view.physicalSize = const Size(1280, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.getData') return {'text': _link};
    if (call.method == 'Clipboard.hasStrings') return {'value': true};
    return null;
  });
  messenger.setMockMethodCallHandler(device, (_) async => null);
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(device, null);
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLettThemeData(lettThemes.first),
      builder: (_, child) => DesktopScope(enabled: true, child: child!),
      home: Scaffold(body: Builder(builder: home)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _ctrlV(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Finder _field(String hint) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == hint,
);

String _text(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('title editor pastes into the focused field', (tester) async {
    final dir = Directory.systemTemp.createTempSync('lettlist-paste');
    addTearDown(() => dir.deleteSync(recursive: true));
    final library = MobileLibrary(File('${dir.path}/library.json'));
    await _pump(
      tester,
      (context) => TextButton(
        onPressed: () => showEditTitleSheet(context, library, null),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final cover = _field('Ссылка https://... или локальный файл');
    final source = _field('https://...');

    await tester.tap(source);
    await tester.pumpAndSettle();
    await _ctrlV(tester);
    expect(_text(tester, source), _link);
    expect(_text(tester, cover), isEmpty);

    await tester.tap(cover);
    await tester.pumpAndSettle();
    await _ctrlV(tester);
    expect(_text(tester, cover), _link);
    await tester.pumpWidget(const SizedBox());
  }, variant: windows);

  testWidgets('task editor pastes into the focused field', (tester) async {
    await _pump(tester, (_) => const TaskEditor(task: null));
    final cover = _field('Ссылка на обложку (необязательно)');
    final name = find.byType(TextField).first;

    await tester.tap(name);
    await tester.pumpAndSettle();
    await _ctrlV(tester);
    expect(_text(tester, name), _link);
    expect(_text(tester, cover), isEmpty);
  }, variant: windows);
}
