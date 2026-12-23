import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

const double kPageGutter = 16;
const double kTextInset = 4;
const double kCardInset = 16;
const double kSectionGap = 24;

class LettTheme extends ThemeExtension<LettTheme> {
  const LettTheme({
    required this.id,
    required this.name,
    required this.ground,
    required this.surface,
    required this.raised,
    required this.hover,
    required this.edge,
    required this.ink,
    required this.dim,
    required this.quiet,
    required this.accent,
    required this.darkInk,
    required this.error,
    this.brightness = Brightness.dark,
  });

  final String id;
  final String name;
  final Color ground;
  final Color surface;
  final Color raised;
  final Color hover;
  final Color edge;
  final Color ink;
  final Color dim;
  final Color quiet;
  final Color accent;
  final Color darkInk;
  final Color error;
  final Brightness brightness;

  bool get isLight => brightness == Brightness.light;

  TextStyle get sectionLabelStyle =>
      TextStyle(color: dim, fontSize: 12, letterSpacing: 1.2);

  @override
  LettTheme copyWith({
    String? id,
    String? name,
    Color? ground,
    Color? surface,
    Color? raised,
    Color? hover,
    Color? edge,
    Color? ink,
    Color? dim,
    Color? quiet,
    Color? accent,
    Color? darkInk,
    Color? error,
    Brightness? brightness,
  }) => LettTheme(
    id: id ?? this.id,
    name: name ?? this.name,
    ground: ground ?? this.ground,
    surface: surface ?? this.surface,
    raised: raised ?? this.raised,
    hover: hover ?? this.hover,
    edge: edge ?? this.edge,
    ink: ink ?? this.ink,
    dim: dim ?? this.dim,
    quiet: quiet ?? this.quiet,
    accent: accent ?? this.accent,
    darkInk: darkInk ?? this.darkInk,
    error: error ?? this.error,
    brightness: brightness ?? this.brightness,
  );

  @override
  LettTheme lerp(ThemeExtension<LettTheme>? other, double t) {
    if (other is! LettTheme) return this;
    return LettTheme(
      id: t < 0.5 ? id : other.id,
      name: t < 0.5 ? name : other.name,
      ground: Color.lerp(ground, other.ground, t) ?? ground,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      raised: Color.lerp(raised, other.raised, t) ?? raised,
      hover: Color.lerp(hover, other.hover, t) ?? hover,
      edge: Color.lerp(edge, other.edge, t) ?? edge,
      ink: Color.lerp(ink, other.ink, t) ?? ink,
      dim: Color.lerp(dim, other.dim, t) ?? dim,
      quiet: Color.lerp(quiet, other.quiet, t) ?? quiet,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      darkInk: Color.lerp(darkInk, other.darkInk, t) ?? darkInk,
      error: Color.lerp(error, other.error, t) ?? error,
      brightness: t < 0.5 ? brightness : other.brightness,
    );
  }
}

const List<LettTheme> lettThemes = [
  LettTheme(
    id: 'silver',
    name: 'Серебро',
    ground: Color(0xFF141416),
    surface: Color(0xFF1C1C1F),
    raised: Color(0xFF252528),
    hover: Color(0xFF36363B),
    edge: Color(0xFF303034),
    ink: Color(0xFFF3F3F5),
    dim: Color(0xFFA8A8B1),
    quiet: Color(0xFF85858F),
    accent: Color(0xFFE4E4EB),
    darkInk: Color(0xFF17171A),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'lettudio',
    name: 'Lettudio',
    ground: Color(0xFF161616),
    surface: Color(0xFF232323),
    raised: Color(0xFF323232),
    hover: Color(0xFF424242),
    edge: Color(0xFF3B3B3B),
    ink: Color(0xFFEDEDED),
    dim: Color(0xFFB5B5B5),
    quiet: Color(0xFF8F8F8F),
    accent: Color(0xFFCFA3CC),
    darkInk: Color(0xFF1D121D),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'indigo',
    name: 'Индиго',
    ground: Color(0xFF0C0E14),
    surface: Color(0xFF141821),
    raised: Color(0xFF1E2432),
    hover: Color(0xFF2B3447),
    edge: Color(0xFF283144),
    ink: Color(0xFFECEFF4),
    dim: Color(0xFFA8B2C6),
    quiet: Color(0xFF8B95AA),
    accent: Color(0xFF7AA2F7),
    darkInk: Color(0xFF0C162B),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'dusk',
    name: 'Сумерки',
    ground: Color(0xFF1E1F22),
    surface: Color(0xFF2B2D31),
    raised: Color(0xFF383A40),
    hover: Color(0xFF474A52),
    edge: Color(0xFF42454D),
    ink: Color(0xFFF2F3F5),
    dim: Color(0xFFB5BAC1),
    quiet: Color(0xFF949BA4),
    accent: Color(0xFF6470F0),
    darkInk: Color(0xFFFFFFFF),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'oled',
    name: 'OLED',
    ground: Color(0xFF000000),
    surface: Color(0xFF09090B),
    raised: Color(0xFF141418),
    hover: Color(0xFF232329),
    edge: Color(0xFF1E1E24),
    ink: Color(0xFFFAFAFA),
    dim: Color(0xFFA1A1AA),
    quiet: Color(0xFF71717A),
    accent: Color(0xFFE4E4E7),
    darkInk: Color(0xFF09090B),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'emerald',
    name: 'Изумруд',
    ground: Color(0xFF121212),
    surface: Color(0xFF1A1A1A),
    raised: Color(0xFF282828),
    hover: Color(0xFF363636),
    edge: Color(0xFF323232),
    ink: Color(0xFFFFFFFF),
    dim: Color(0xFFB3B3B3),
    quiet: Color(0xFF878787),
    accent: Color(0xFF2BC46A),
    darkInk: Color(0xFF082413),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'sunset',
    name: 'Закат',
    ground: Color(0xFF16110F),
    surface: Color(0xFF201916),
    raised: Color(0xFF2C221E),
    hover: Color(0xFF3B2E29),
    edge: Color(0xFF372B26),
    ink: Color(0xFFF5EDE8),
    dim: Color(0xFFBEB0A7),
    quiet: Color(0xFFA8968C),
    accent: Color(0xFFFF8A5B),
    darkInk: Color(0xFF281108),
    error: Color(0xFFF4A59C),
  ),
  LettTheme(
    id: 'ocean',
    name: 'Океан',
    ground: Color(0xFF0B1417),
    surface: Color(0xFF111D21),
    raised: Color(0xFF1A2A30),
    hover: Color(0xFF243A42),
    edge: Color(0xFF21363E),
    ink: Color(0xFFE6F2F4),
    dim: Color(0xFFA3BCC2),
    quiet: Color(0xFF86A3AA),
    accent: Color(0xFF4FD1C5),
    darkInk: Color(0xFF082725),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'sakura',
    name: 'Сакура',
    ground: Color(0xFF161214),
    surface: Color(0xFF201A1D),
    raised: Color(0xFF2C2328),
    hover: Color(0xFF3B2F36),
    edge: Color(0xFF372C32),
    ink: Color(0xFFF6ECF0),
    dim: Color(0xFFC2B0B8),
    quiet: Color(0xFFA8949D),
    accent: Color(0xFFF48FB1),
    darkInk: Color(0xFF2C0F1A),
    error: Color(0xFFF4A5A5),
  ),
  LettTheme(
    id: 'mocha',
    name: 'Мокко',
    ground: Color(0xFF15120F),
    surface: Color(0xFF1F1A16),
    raised: Color(0xFF2B241F),
    hover: Color(0xFF3A312A),
    edge: Color(0xFF362D27),
    ink: Color(0xFFF1EAE3),
    dim: Color(0xFFBBAE9F),
    quiet: Color(0xFFA39686),
    accent: Color(0xFFD9A066),
    darkInk: Color(0xFF26180A),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'forest',
    name: 'Лес',
    ground: Color(0xFF0E1310),
    surface: Color(0xFF151C17),
    raised: Color(0xFF1F2922),
    hover: Color(0xFF2A382E),
    edge: Color(0xFF27342B),
    ink: Color(0xFFE8F0EA),
    dim: Color(0xFFA7BAA9),
    quiet: Color(0xFF8DA394),
    accent: Color(0xFF7FD3A3),
    darkInk: Color(0xFF0B2617),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'midnight',
    name: 'Midnight',
    ground: Color(0xFF0F1216),
    surface: Color(0xFF181D23),
    raised: Color(0xFF232A33),
    hover: Color(0xFF303A45),
    edge: Color(0xFF36414D),
    ink: Color(0xFFE6EDF3),
    dim: Color(0xFFA8B5C4),
    quiet: Color(0xFF8796A6),
    accent: Color(0xFF7FD1B9),
    darkInk: Color(0xFF0C3229),
    error: Color(0xFFF1AAA8),
  ),
  LettTheme(
    id: 'material-dark',
    name: 'Material Dark',
    ground: Color(0xFF141218),
    surface: Color(0xFF1C1A1F),
    raised: Color(0xFF2B2930),
    hover: Color(0xFF4A4458),
    edge: Color(0xFF393540),
    ink: Color(0xFFE6E0E9),
    dim: Color(0xFFCAC4D0),
    quiet: Color(0xFFA098AC),
    accent: Color(0xFFD0BCFF),
    darkInk: Color(0xFF271344),
    error: Color(0xFFCF6679),
  ),
  LettTheme(
    id: 'material-light',
    name: 'Material Light',
    ground: Color(0xFFFEF7FF),
    surface: Color(0xFFF3EDF7),
    raised: Color(0xFFECE6F0),
    hover: Color(0xFFDED5E8),
    edge: Color(0xFFD7CDDF),
    ink: Color(0xFF1D1B20),
    dim: Color(0xFF49454F),
    quiet: Color(0xFF655D6D),
    accent: Color(0xFF6750A4),
    darkInk: Color(0xFFFFFFFF),
    error: Color(0xFF9E2529),
    brightness: Brightness.light,
  ),
  LettTheme(
    id: 'material-blue',
    name: 'Material Blue',
    ground: Color(0xFF111418),
    surface: Color(0xFF1D2024),
    raised: Color(0xFF272A2F),
    hover: Color(0xFF343942),
    edge: Color(0xFF383D47),
    ink: Color(0xFFE1E2E8),
    dim: Color(0xFFC3C6CF),
    quiet: Color(0xFF969BA8),
    accent: Color(0xFFA8C8FF),
    darkInk: Color(0xFF0B2549),
    error: Color(0xFFFFB4AB),
  ),
  LettTheme(
    id: 'material-green',
    name: 'Material Green',
    ground: Color(0xFF10140F),
    surface: Color(0xFF1C211B),
    raised: Color(0xFF262B25),
    hover: Color(0xFF333B31),
    edge: Color(0xFF374035),
    ink: Color(0xFFE0E4DB),
    dim: Color(0xFFC2C8BC),
    quiet: Color(0xFF939C8C),
    accent: Color(0xFF9AD49A),
    darkInk: Color(0xFF0E2B12),
    error: Color(0xFFFFB4AB),
  ),
  LettTheme(
    id: 'material-amoled',
    name: 'Material AMOLED',
    ground: Color(0xFF000000),
    surface: Color(0xFF141316),
    raised: Color(0xFF211F24),
    hover: Color(0xFF2F2C35),
    edge: Color(0xFF2D2A33),
    ink: Color(0xFFEDE6F0),
    dim: Color(0xFFC4BECB),
    quiet: Color(0xFF9790A1),
    accent: Color(0xFFD7C4FF),
    darkInk: Color(0xFF271344),
    error: Color(0xFFFFB4AB),
  ),
  LettTheme(
    id: 'oneui9-dark',
    name: 'One UI 9 Dark',
    ground: Color(0xFF000000),
    surface: Color(0xFF181818),
    raised: Color(0xFF2A2A2A),
    hover: Color(0xFF383838),
    edge: Color(0xFF2E2E2E),
    ink: Color(0xFFFAFAFA),
    dim: Color(0xFFB5B5B5),
    quiet: Color(0xFF9C9C9C),
    accent: Color(0xFF3E91FF),
    darkInk: Color(0xFFFFFFFF),
    error: Color(0xFFFF6B6B),
  ),
  LettTheme(
    id: 'oneui9-galaxy-ai',
    name: 'One UI 9 Galaxy AI',
    ground: Color(0xFF05050A),
    surface: Color(0xFF15151F),
    raised: Color(0xFF262634),
    hover: Color(0xFF343448),
    edge: Color(0xFF303044),
    ink: Color(0xFFF5F4FF),
    dim: Color(0xFFB7B5CF),
    quiet: Color(0xFF9D9BB8),
    accent: Color(0xFF8B93FF),
    darkInk: Color(0xFF101238),
    error: Color(0xFFFFB4AB),
  ),
  LettTheme(
    id: 'oneui9-light',
    name: 'One UI 9 Light',
    ground: Color(0xFFF4F4F6),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFE7E7EA),
    hover: Color(0xFFD8D8DE),
    edge: Color(0xFFD4D4DA),
    ink: Color(0xFF111111),
    dim: Color(0xFF525257),
    quiet: Color(0xFF6F6F73),
    accent: Color(0xFF0A7CFF),
    darkInk: Color(0xFFFFFFFF),
    error: Color(0xFFC62828),
    brightness: Brightness.light,
  ),
];

LettTheme themeById(String? id) {
  if (id == null || id.isEmpty) return lettThemes.first;
  for (final theme in lettThemes) {
    if (theme.id == id) return theme;
  }
  return lettThemes.first;
}

final _themeData = <(LettTheme, TargetPlatform), ThemeData>{};

/// Готовая тема переиспользуется: корень приложения перестраивается при каждом
/// уведомлении библиотеки, а новый экземпляр ThemeData заставлял бы MaterialApp
/// каждый раз проигрывать 200 мс смены темы по всему окну.
ThemeData buildLettThemeData(LettTheme t) => _themeData[(
  t,
  defaultTargetPlatform,
)] ??= _createThemeData(t);

ThemeData _createThemeData(LettTheme t) {
  final scheme = ColorScheme(
    brightness: t.brightness,
    primary: t.accent,
    onPrimary: t.darkInk,
    primaryContainer: t.raised,
    onPrimaryContainer: t.ink,
    secondary: t.accent,
    onSecondary: t.darkInk,
    secondaryContainer: t.raised,
    onSecondaryContainer: t.ink,
    tertiary: t.dim,
    onTertiary: t.ground,
    error: t.error,
    onError: t.isLight ? Colors.white : t.ground,
    surface: t.surface,
    onSurface: t.ink,
    onSurfaceVariant: t.dim,
    surfaceContainerLowest: t.ground,
    surfaceContainerLow: t.surface,
    surfaceContainer: t.surface,
    surfaceContainerHigh: t.raised,
    surfaceContainerHighest: t.hover,
    outline: t.edge,
    outlineVariant: t.edge,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: t.ink,
    onInverseSurface: t.ground,
    inversePrimary: t.accent,
  );

  // Волна, вспышка и «ореол» при нажатии — язык тач-экрана. На ПК под курсором
  // остаётся подсветка наведения, а нажатие ничего не анимирует.
  final pointer = isPointerPlatform(defaultTargetPlatform);
  final stillWhenPressed = pointer
      ? WidgetStateProperty.resolveWith<Color?>(
          (states) => states.contains(WidgetState.pressed)
              ? Colors.transparent
              : null,
        )
      : null;

  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Nunito',
    brightness: t.brightness,
    splashFactory: pointer ? NoSplash.splashFactory : InkRipple.splashFactory,
    splashColor: pointer ? Colors.transparent : t.ink.withValues(alpha: 0.08),
    highlightColor: pointer
        ? Colors.transparent
        : t.ink.withValues(alpha: 0.06),
    checkboxTheme: CheckboxThemeData(overlayColor: stillWhenPressed),
    switchTheme: SwitchThemeData(overlayColor: stillWhenPressed),
    hoverColor: t.hover.withValues(alpha: 0.55),
    scaffoldBackgroundColor: t.ground,
    canvasColor: t.ground,
    // Переходы между экранами без «снимков» страниц: на Android снимок
    // (особенно страницы с размытием фона) в первый кадр мог прийти белым,
    // отсюда белая вспышка при открытии пунктов из «Ещё». Фон под переходом —
    // цвет фона темы.
    pageTransitionsTheme: PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(
          allowSnapshotting: false,
          fallbackColor: t.ground,
        ),
        TargetPlatform.windows: ZoomPageTransitionsBuilder(
          allowSnapshotting: false,
          backgroundColor: t.ground,
        ),
        TargetPlatform.linux: ZoomPageTransitionsBuilder(
          allowSnapshotting: false,
          backgroundColor: t.ground,
        ),
      },
    ),
    dividerColor: t.edge,
    colorScheme: scheme,
    appBarTheme: AppBarTheme(
      backgroundColor: t.ground,
      foregroundColor: t.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      color: t.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: kCardInset),
      minTileHeight: 56,
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      tilePadding: EdgeInsets.symmetric(horizontal: kCardInset),
    ),
    dividerTheme: DividerThemeData(
      color: t.edge,
      indent: kCardInset,
      endIndent: kCardInset,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: t.raised,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: kCardInset,
        vertical: 14,
      ),
      hintStyle: TextStyle(color: t.quiet),
      labelStyle: TextStyle(color: t.dim),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: t.edge.withValues(alpha: 0.4)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: t.accent, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.accent,
        foregroundColor: t.darkInk,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: t.ink,
        side: BorderSide(color: t.edge),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: t.raised.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.edge),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: t.isLight ? 0.14 : 0.36),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      textStyle: TextStyle(
        color: t.ink,
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      waitDuration: const Duration(milliseconds: 450),
      preferBelow: true,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: t.accent,
      inactiveTrackColor: t.raised,
      thumbColor: t.accent,
      overlayColor: pointer
          ? Colors.transparent
          : t.accent.withValues(alpha: 0.16),
      trackHeight: 4,
      tickMarkShape: SliderTickMarkShape.noTickMark,
      valueIndicatorColor: t.raised,
      valueIndicatorTextStyle: TextStyle(
        color: t.ink,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: t.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: t.edge),
      ),
      textStyle: TextStyle(color: t.ink, fontSize: 13.5),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: t.accent,
      selectionColor: t.accent.withValues(alpha: 0.28),
      selectionHandleColor: t.accent,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(t.edge),
      radius: const Radius.circular(999),
      thickness: const WidgetStatePropertyAll(6),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: t.raised,
      contentTextStyle: TextStyle(color: t.ink),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    extensions: [t],
  );
}

/// Платформы с мышью: эффекты нажатия с телефона там отключены.
bool isPointerPlatform(TargetPlatform platform) => switch (platform) {
  TargetPlatform.windows ||
  TargetPlatform.linux ||
  TargetPlatform.macOS => true,
  _ => false,
};

extension LettThemeContext on BuildContext {
  LettTheme get lt => Theme.of(this).extension<LettTheme>() ?? lettThemes.first;
}
