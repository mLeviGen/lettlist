import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/themes.dart';
import 'package:lettlist/ui_parts.dart';
import 'package:material_ui/material_ui.dart';

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.linux,
  TargetPlatform.macOS,
});

Widget _app(Widget child) => MaterialApp(
  theme: buildLettThemeData(lettThemes.first),
  home: Scaffold(body: Center(child: child)),
);

Future<TestGesture> _press(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.text('Кнопка')),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  return gesture;
}

double _width(WidgetTester tester) =>
    tester.getRect(find.byKey(const Key('target'))).width;

const _target = PressScale(
  child: SizedBox(
    key: Key('target'),
    width: 200,
    height: 60,
    child: Center(child: Text('Кнопка')),
  ),
);

void main() {
  testWidgets('на ПК кнопка не сжимается при нажатии', (tester) async {
    await tester.pumpWidget(_app(_target));
    final gesture = await _press(tester);
    expect(_width(tester), 200);
    expect(tester.hasRunningAnimations, isFalse);
    await gesture.up();
    await tester.pumpAndSettle();
  }, variant: _desktop);

  testWidgets('на Android сжатие осталось', (tester) async {
    await tester.pumpWidget(_app(_target));
    final gesture = await _press(tester);
    expect(_width(tester), lessThan(200));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_width(tester), 200);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('на ПК нет волны и подсветки нажатия', (tester) async {
    final theme = buildLettThemeData(lettThemes.first);
    expect(theme.splashFactory, NoSplash.splashFactory);
    expect(theme.highlightColor, Colors.transparent);
    expect(theme.sliderTheme.overlayColor, Colors.transparent);
    // Наведение мышью по-прежнему подсвечивает.
    expect(theme.hoverColor.a, greaterThan(0));
  }, variant: _desktop);

  testWidgets('на Android волна осталась', (tester) async {
    final theme = buildLettThemeData(lettThemes.first);
    expect(theme.splashFactory, InkRipple.splashFactory);
    expect(theme.highlightColor.a, greaterThan(0));
    expect(theme.sliderTheme.overlayColor!.a, greaterThan(0));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('повторная сборка с той же темой не запускает анимацию темы', (
    tester,
  ) async {
    var builds = 0;
    Widget app() => _app(
      Builder(
        builder: (context) {
          Theme.of(context);
          builds++;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    builds = 0;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(builds, 1);
  }, variant: const TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.windows,
  }));
}
