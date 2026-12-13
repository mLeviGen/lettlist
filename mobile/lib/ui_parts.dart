import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'poster_cache.dart';
import 'profile_section.dart';
import 'themes.dart';
import 'updates.dart';
import 'haptics.dart';

/// Wraps any child with a subtle tactile press-scale animation without
/// competing in the gesture arena.
class PressScale extends StatefulWidget {
  const PressScale({
    required this.child,
    this.downScale = 0.97,
    this.enabled = true,
    super.key,
  });

  final Widget child;
  final double downScale;
  final bool enabled;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!widget.enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => _setPressed(true),
    onPointerUp: (_) => _setPressed(false),
    onPointerCancel: (_) => _setPressed(false),
    child: AnimatedScale(
      scale: _pressed ? widget.downScale : 1.0,
      duration: const Duration(milliseconds: 90),
      curve: Curves.easeOutCubic,
      child: widget.child,
    ),
  );
}

const double lettPageGutter = 16;
const double lettTextInset = 4;
const double lettSectionGap = 24;

class LettListTabs extends StatelessWidget {
  const LettListTabs({
    required this.selectedIndex,
    required this.onSelected,
    super.key,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const _tabs = [
    (Icons.ondemand_video_rounded, 'Очередь'),
    (Icons.checklist_rounded, 'Дела'),
    (Icons.bar_chart_rounded, 'Статистика'),
    (Icons.more_horiz_rounded, 'Ещё'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = context.lt;
    final animate = !MediaQuery.disableAnimationsOf(context);
    final duration = animate
        ? const Duration(milliseconds: 220)
        : Duration.zero;
    final indicator = Color.lerp(theme.raised, theme.ink, 0.08)!;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.symmetric(horizontal: lettPageGutter),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: theme.surface,
          shape: StadiumBorder(side: BorderSide(color: theme.edge)),
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: SizedBox(
              height: 52,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var index = 0; index < _tabs.length; index++)
                    Expanded(child: _tab(index, theme, indicator, duration)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(int index, LettTheme theme, Color indicator, Duration duration) {
    final (icon, label) = _tabs[index];
    final selected = selectedIndex == index;
    return Semantics(
      button: true,
      selected: selected,
      child: PressScale(
        enabled: duration != Duration.zero,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: selected ? 1.0 : 0.0),
          duration: duration,
          curve: Curves.easeOutCubic,
          builder: (context, selection, _) {
            final color = Color.lerp(theme.dim, theme.ink, selection);
            return Material(
              color: indicator.withValues(alpha: selection),
              shape: const StadiumBorder(),
              animationDuration: Duration.zero,
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: withHaptic(() => onSelected(index)),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 22, color: color),
                    const SizedBox(height: 2),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.15,
                              color: color,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

VoidCallback? _activeToastDismiss;

/// Shows a sleek frosted rounded floating pill at the top center of the screen.
/// Automatically cancels any previously visible toast.
void showTopToast(BuildContext context, String message, {bool error = false}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  _activeToastDismiss?.call();
  _activeToastDismiss = null;

  late final OverlayEntry entry;
  var removed = false;

  void removeEntry() {
    if (removed) return;
    removed = true;
    if (entry.mounted) {
      entry.remove();
    }
    if (_activeToastDismiss == removeEntry) {
      _activeToastDismiss = null;
    }
  }

  _activeToastDismiss = removeEntry;
  entry = OverlayEntry(
    builder: (overlayContext) => _TopToastOverlay(
      message: message,
      error: error,
      onFinished: removeEntry,
    ),
  );
  overlay.insert(entry);
}

class _TopToastOverlay extends StatefulWidget {
  const _TopToastOverlay({
    required this.message,
    required this.error,
    required this.onFinished,
  });

  final String message;
  final bool error;
  final VoidCallback onFinished;

  @override
  State<_TopToastOverlay> createState() => _TopToastOverlayState();
}

class _TopToastOverlayState extends State<_TopToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final Animation<Offset> _slide =
      Tween<Offset>(begin: const Offset(0, -0.4), end: Offset.zero).animate(
        CurvedAnimation(
          parent: _controller,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
      );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  Timer? _dismissTimer;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _dismissTimer = Timer(const Duration(seconds: 3), _dismiss);
  }

  Future<void> _dismiss() async {
    if (!mounted) return;
    try {
      await _controller.reverse();
    } catch (_) {
      // Controller may already be disposed during teardown.
    }
    if (mounted) widget.onFinished();
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final accent = widget.error ? lt.error : lt.accent;
    return Positioned(
      top: 0,
      left: 16,
      right: 16,
      child: SafeArea(
        bottom: false,
        child: IgnorePointer(
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Align(
              alignment: Alignment.topCenter,
              child: SlideTransition(
                position: _slide,
                child: FadeTransition(
                  opacity: _fade,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: lt.surface.withValues(alpha: 0.84),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: widget.error
                                ? lt.error.withValues(alpha: 0.65)
                                : lt.edge.withValues(alpha: 0.85),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: lt.isLight ? 0.12 : 0.34,
                              ),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                widget.error
                                    ? Icons.error_outline_rounded
                                    : Icons.check_circle_outline_rounded,
                                size: 17,
                                color: accent,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  widget.message,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: lt.ink,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Human-readable countdown label for sequel release dates.
String sequelCountdownLabel(DateTime when) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(when.year, when.month, when.day);
  final days = target.difference(today).inDays;
  if (days > 1) return 'через $days дн.';
  if (days == 1) return 'завтра';
  if (days == 0) return 'сегодня';
  return 'уже вышло';
}

String formatShortDate(DateTime value) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(value.day)}.${two(value.month)}.${value.year}';
}

bool _isValidHttpUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

Future<void> _requestAlertsPermission() async {
  try {
    await device.invokeMethod<void>('enableAlerts');
  } on MissingPluginException {
    // No native device in widget/unit tests.
  } on PlatformException {
    // Platform notification permission can be denied independently.
  }
}

/// Theme-aware confirmation dialog helper.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  String confirmLabel = 'Подтвердить',
  bool destructive = false,
}) async {
  final lt = context.lt;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: lt.surface,
      title: Text(title, style: TextStyle(color: lt.ink)),
      content: message == null
          ? null
          : Text(message, style: TextStyle(color: lt.dim)),
      actions: [
        TextButton(
          onPressed: withHaptic(() => Navigator.pop(dialogContext, false)),
          child: const Text('Отмена'),
        ),
        PressScale(
          child: FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: lt.error,
                    foregroundColor: lt.darkInk,
                  )
                : null,
            onPressed: withHaptic(() => Navigator.pop(dialogContext, true)),
            child: Text(confirmLabel),
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}

class MoreMenu extends StatelessWidget {
  const MoreMenu({
    required this.library,
    required this.onOpenBridge,
    super.key,
  });

  final MobileLibrary library;
  final VoidCallback onOpenBridge;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final profileSubtitle = library.hubConnected
        ? (library.profileName.isNotEmpty
              ? library.profileName
              : (library.profileHandle.isNotEmpty
                    ? '@${library.profileHandle}'
                    : 'Подключено'))
        : 'Войти';
    final actions = <(IconData, String, String?, VoidCallback)>[
      (
        Icons.person_outline_rounded,
        'Профиль',
        profileSubtitle,
        () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                ProfilePage(library: library, onOpenBridge: onOpenBridge),
          ),
        ),
      ),
      (
        Icons.palette_outlined,
        'Темы',
        themeById(library.themeId).name,
        () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => ThemesPage(library: library)),
        ),
      ),
      (
        Icons.vibration_rounded,
        'Вибрация',
        hapticLevelNames[library.hapticLevel],
        () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => VibrationPage(library: library)),
        ),
      ),
      (
        Icons.system_update_rounded,
        'Обновления',
        null,
        () => Navigator.of(context)
            .push<void>(MaterialPageRoute(builder: (_) => const UpdatesPage())),
      ),
    ];
    final avatar = library.profileAvatarBytes;
    final profileLabel = library.profileName.isNotEmpty
        ? library.profileName
        : (library.profileHandle.isNotEmpty ? library.profileHandle : 'LL');
    return ListView(
      padding: EdgeInsets.fromLTRB(
        lettPageGutter,
        8 + MediaQuery.paddingOf(context).top,
        lettPageGutter,
        18,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: lettTextInset),
          child: Text('ЕЩЁ', style: lt.sectionLabelStyle),
        ),
        const SizedBox(height: 10),
        Material(
          color: lt.surface,
          borderRadius: BorderRadius.circular(28),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (icon, label, subtitle, open) in actions)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  leading: label == 'Профиль' && avatar != null
                      ? CircleAvatar(
                          radius: 13,
                          backgroundImage: MemoryImage(avatar),
                        )
                      : label == 'Профиль' && library.hubConnected
                      ? Container(
                          width: 26,
                          height: 26,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [lt.raised, lt.accent],
                            ),
                          ),
                          child: Text(
                            profileInitials(profileLabel),
                            style: TextStyle(
                              color: lt.darkInk,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      : Icon(icon, size: 22, color: lt.dim),
                  title: Text(label),
                  subtitle: subtitle == null
                      ? null
                      : Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                  trailing: Icon(Icons.chevron_right_rounded, color: lt.dim),
                  onTap: withHaptic(open),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

const hapticLevelNames = ['Выключена', 'Слабая', 'Обычная', 'Сильная'];

class VibrationPage extends StatelessWidget {
  const VibrationPage({required this.library, super.key});

  final MobileLibrary library;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final lt = context.lt;
      final level = library.hapticLevel;
      return Scaffold(
        body: ScrolledHeaderColumn(
          header: (scrolled) =>
              LettSubpageHeader(title: 'Вибрация', scrolled: scrolled),
          body: Builder(
            builder: (context) => ListView(
              padding: EdgeInsets.fromLTRB(
                17,
                10 + HeaderInset.of(context),
                17,
                24,
              ),
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  decoration: BoxDecoration(
                    color: lt.surface,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Сила',
                              style: TextStyle(color: lt.ink, fontSize: 15),
                            ),
                          ),
                          Text(
                            hapticLevelNames[level],
                            style: TextStyle(
                              color: lt.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: level.toDouble(),
                        min: 0,
                        max: 3,
                        divisions: 3,
                        label: hapticLevelNames[level],
                        onChanged: (value) {
                          final next = value.round();
                          if (next == library.hapticLevel) return;
                          library.setHapticLevel(next);
                          // Feel the chosen strength right away, as in Lettudio.
                          hapticMedium();
                        },
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                  child: Text(
                    'Отклик на нажатия, переключение вкладок, отметки и долгие нажатия. '
                    'Если отклик на касания выключен в настройках Android, приложение не вибрирует.',
                    style: TextStyle(color: lt.dim, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class ThemesPage extends StatefulWidget {
  const ThemesPage({required this.library, super.key});

  final MobileLibrary library;

  @override
  State<ThemesPage> createState() => _ThemesPageState();
}

class _ThemesPageState extends State<ThemesPage> {
  static const _previewCount = 4;
  bool _showAll = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.library,
    builder: (context, _) {
      final library = widget.library;
      final activeId = themeById(library.themeId).id;
      final previewCount = lettThemes.take(_previewCount).length;
      final extraCount = lettThemes.length - previewCount;

      Widget grid(int start, int count) => SliverGrid.builder(
        itemCount: count,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.52,
        ),
        itemBuilder: (context, index) {
          final preset = lettThemes[start + index];
          return _ThemePreviewCard(
            preset: preset,
            selected: preset.id == activeId,
            onTap: tapHaptic(() => library.setTheme(preset.id)),
          );
        },
      );

      return Scaffold(
        body: ScrolledHeaderColumn(
          header: (scrolled) =>
              LettSubpageHeader(title: 'Темы', scrolled: scrolled),
          body: Builder(
            builder: (context) => CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    17,
                    10 + HeaderInset.of(context),
                    17,
                    0,
                  ),
                  sliver: grid(0, previewCount),
                ),
                if (extraCount > 0) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: withHaptic(
                            () => setState(() => _showAll = !_showAll),
                          ),
                          icon: Icon(
                            _showAll
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                          ),
                          label: Text(_showAll ? 'Свернуть' : 'Все темы'),
                        ),
                      ),
                    ),
                  ),
                  if (_showAll)
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 17),
                      sliver: grid(previewCount, extraCount),
                    ),
                ],
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 16 + MediaQuery.paddingOf(context).bottom,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final LettTheme preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return PressScale(
      downScale: 0.97,
      child: Material(
        color: lt.surface,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: withHaptic(onTap),
          borderRadius: BorderRadius.circular(18),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected ? lt.accent : lt.edge,
                width: selected ? 1.8 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: preset.ground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: preset.edge),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: preset.surface,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'LettList',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: preset.ink,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: preset.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        preset.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: lt.ink,
                          fontSize: 12.5,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (selected) ...[
                      const SizedBox(width: 4),
                      Icon(Icons.check_rounded, size: 16, color: lt.accent),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet for setting or clearing a title's SequelDate reminder.
Future<void> showSequelDateDialog(
  BuildContext context,
  MobileLibrary library,
  Fields title,
) async {
  final titleId = title['Id'] as String;
  final currentTicks = title['SequelDate'] as int? ?? 0;
  final currentDate = currentTicks > 0 ? fromTicks(currentTicks) : null;

  Future<void> applyDate(BuildContext sheetContext, DateTime? picked) async {
    if (picked == null) {
      library.setSequelDate(titleId, 0);
      if (sheetContext.mounted) Navigator.pop(sheetContext);
      if (context.mounted) showTopToast(context, 'Дата продолжения убрана.');
      return;
    }
    final local = DateTime(picked.year, picked.month, picked.day, 10);
    library.setSequelDate(titleId, ticks(local));
    unawaited(_requestAlertsPermission());
    if (sheetContext.mounted) Navigator.pop(sheetContext);
    if (context.mounted) {
      showTopToast(
        context,
        'Напоминание о продолжении: ${formatShortDate(local)}.',
      );
    }
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.lt.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      final lt = sheetContext.lt;
      final now = DateTime.now();
      return Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: lt.edge,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Продолжение тайтла',
              style: TextStyle(
                color: lt.ink,
                fontSize: 21,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              title['Name'] as String? ?? '',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: lt.ink,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Укажите дату выхода продолжения — приложение напомнит за 3 дня до неё.',
              style: TextStyle(color: lt.dim, fontSize: 13),
            ),
            if (currentDate != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: lt.raised,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.notifications_active_outlined,
                      size: 18,
                      color: lt.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${formatShortDate(currentDate)} · ${sequelCountdownLabel(currentDate)}',
                        style: TextStyle(
                          color: lt.ink,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _quickPill(
                  sheetContext,
                  label: 'Через неделю',
                  onTap: tapHaptic(
                    () => applyDate(
                      sheetContext,
                      now.add(const Duration(days: 7)),
                    ),
                  ),
                ),
                _quickPill(
                  sheetContext,
                  label: 'Через месяц',
                  onTap: tapHaptic(
                    () => applyDate(
                      sheetContext,
                      DateTime(now.year, now.month + 1, now.day),
                    ),
                  ),
                ),
                _quickPill(
                  sheetContext,
                  label: 'Через 3 месяца',
                  onTap: tapHaptic(
                    () => applyDate(
                      sheetContext,
                      DateTime(now.year, now.month + 3, now.day),
                    ),
                  ),
                ),
                _quickPill(
                  sheetContext,
                  label: 'Выбрать дату…',
                  emphasized: true,
                  icon: Icons.calendar_today_rounded,
                  onTap: tapHaptic(() async {
                    final first = DateTime(now.year - 1);
                    final last = DateTime(now.year + 10);
                    final base =
                        currentDate ?? now.add(const Duration(days: 30));
                    final initial = base.isBefore(first) || base.isAfter(last)
                        ? now
                        : base;
                    final picked = await showDatePicker(
                      context: sheetContext,
                      initialDate: initial,
                      firstDate: first,
                      lastDate: last,
                    );
                    if (picked != null && sheetContext.mounted) {
                      await applyDate(sheetContext, picked);
                    }
                  }),
                ),
                if (currentDate != null)
                  _quickPill(
                    sheetContext,
                    label: 'Убрать дату',
                    destructive: true,
                    onTap: tapHaptic(() => applyDate(sheetContext, null)),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

Widget _quickPill(
  BuildContext context, {
  required String label,
  required VoidCallback onTap,
  IconData? icon,
  bool emphasized = false,
  bool destructive = false,
}) {
  final lt = context.lt;
  final bg = emphasized
      ? lt.accent
      : destructive
      ? lt.error.withValues(alpha: 0.14)
      : lt.raised;
  final fg = emphasized
      ? lt.darkInk
      : destructive
      ? lt.error
      : lt.ink;
  return PressScale(
    child: Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: withHaptic(onTap),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Full title editor bottom sheet with live CachedPoster preview.
Future<Fields?> showEditTitleSheet(
  BuildContext context,
  MobileLibrary library,
  Fields? title, {
  String? defaultCollection,
}) async {
  final saved = await showModalBottomSheet<Fields>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.lt.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) =>
        _EditTitleSheet(title: title, defaultCollection: defaultCollection),
  );
  if (saved == null) return null;
  library.putTitle(saved);
  if (context.mounted) {
    showTopToast(
      context,
      title == null ? 'Запись добавлена.' : 'Карточка обновлена.',
    );
  }
  return saved;
}

class _EditTitleSheet extends StatefulWidget {
  const _EditTitleSheet({this.title, this.defaultCollection});

  final Fields? title;
  final String? defaultCollection;

  @override
  State<_EditTitleSheet> createState() => _EditTitleSheetState();
}

class _EditTitleSheetState extends State<_EditTitleSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.title?['Name'] as String? ?? '',
  );
  late final TextEditingController _poster = TextEditingController(
    text: widget.title?['Poster'] as String? ?? '',
  );
  late final TextEditingController _source = TextEditingController(
    text: widget.title?['SourceUrl'] as String? ?? '',
  );
  late final TextEditingController _collection = TextEditingController(
    text:
        (widget.title?['Collection'] as String?) ??
        widget.defaultCollection ??
        '',
  );
  late final TextEditingController _notes = TextEditingController(
    text: widget.title?['Notes'] as String? ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _poster.dispose();
    _source.dispose();
    _collection.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final poster = _poster.text.trim();
    final source = _source.text.trim();
    final collection = _collection.text.trim();
    final notes = _notes.text.trim();

    if (name.isEmpty) {
      setState(() => _error = 'Введи название тайтла.');
      return;
    }
    if (poster.isNotEmpty && !_isValidHttpUrl(poster)) {
      setState(
        () => _error = 'Обложка должна быть ссылкой http:// или https://.',
      );
      return;
    }
    if (source.isNotEmpty && !_isValidHttpUrl(source)) {
      setState(
        () => _error = 'Ссылка на страницу должна быть http:// или https://.',
      );
      return;
    }

    final base = widget.title ?? newTitle(name);
    Navigator.pop(context, <String, dynamic>{
      ...base,
      'Name': name,
      'Poster': poster.isEmpty ? null : poster,
      'SourceUrl': source.isEmpty ? null : source,
      'Collection': collection.isEmpty ? null : collection,
      'Notes': notes.isEmpty ? null : notes,
    });
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final previewUrl = _poster.text.trim();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: lt.edge,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              widget.title == null ? 'Новая запись' : 'Редактировать тайтл',
              style: TextStyle(
                color: lt.ink,
                fontSize: 21,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                CachedPoster(
                  url: _isValidHttpUrl(previewUrl) ? previewUrl : null,
                  width: 48,
                  height: 64,
                  radius: 10,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Предпросмотр обложки',
                        style: TextStyle(
                          color: lt.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        previewUrl.isEmpty
                            ? 'Вставьте прямую ссылку на изображение'
                            : 'Обновляется по мере ввода ссылки',
                        style: TextStyle(color: lt.dim, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (previewUrl.isNotEmpty)
                  PressScale(
                    child: TextButton(
                      onPressed: withHaptic(() {
                        _poster.clear();
                        setState(() => _error = null);
                      }),
                      child: const Text('Убрать'),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Название',
                fillColor: lt.raised,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _poster,
              keyboardType: TextInputType.url,
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                labelText: 'Обложка (ссылка http(s)://)',
                fillColor: lt.raised,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _source,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'Ссылка на страницу',
                fillColor: lt.raised,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _collection,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Подборка',
                fillColor: lt.raised,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 4,
              maxLength: 1000,
              decoration: InputDecoration(
                labelText: 'Заметки',
                hintText: 'Заметки к тайтлу…',
                fillColor: lt.raised,
                counterText: '',
              ),
            ),
            if (_error case final err?) ...[
              const SizedBox(height: 8),
              Text(err, style: TextStyle(color: lt.error, fontSize: 13)),
            ],
            const SizedBox(height: 14),
            PressScale(
              child: FilledButton(
                onPressed: withHaptic(_save),
                child: const Text('Сохранить'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet for collection actions (rename, add item, clear, delete).
Future<void> showCollectionActionsSheet(
  BuildContext context,
  MobileLibrary library,
  String name,
  String currentCategory,
) async {
  final isUnnamed = name.trim().isEmpty;
  final matchingCount = library.titles.where((t) {
    final col = (t['Collection'] as String? ?? '').trim();
    return isUnnamed
        ? col.isEmpty && category(t) == currentCategory
        : col == name;
  }).length;

  final action = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    backgroundColor: context.lt.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      final lt = sheetContext.lt;
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: lt.edge,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: lt.raised,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.folder_outlined,
                        color: isUnnamed ? lt.dim : lt.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isUnnamed ? 'Без подборки' : name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: lt.ink,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Записей: $matchingCount',
                            style: TextStyle(color: lt.dim, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Divider(color: lt.edge, height: 1),
              const SizedBox(height: 6),
              if (isUnnamed)
                _sheetAction(
                  sheetContext,
                  icon: Icons.drive_file_rename_outline_rounded,
                  label: 'Назначить подборку',
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'assign')),
                )
              else ...[
                _sheetAction(
                  sheetContext,
                  icon: Icons.drive_file_rename_outline_rounded,
                  label: 'Переименовать подборку',
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'rename')),
                ),
                _sheetAction(
                  sheetContext,
                  icon: Icons.add_rounded,
                  label: 'Добавить запись в подборку',
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'add')),
                ),
                _sheetAction(
                  sheetContext,
                  icon: Icons.folder_off_outlined,
                  label: 'Убрать подборку',
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'clear')),
                ),
                _sheetAction(
                  sheetContext,
                  icon: Icons.delete_outline_rounded,
                  label: 'Удалить подборку и записи',
                  destructive: true,
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'remove')),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  if (action == null || !context.mounted) return;

  switch (action) {
    case 'assign':
      final result = await _showRenameCollectionDialog(
        context,
        initialName: '',
        currentCategory: currentCategory,
        assignMode: true,
      );
      if (result == null || !context.mounted) return;
      library.renameCollection(
        '',
        result.name,
        onlyCategory: result.onlyCategory ? currentCategory : null,
      );
      showTopToast(context, 'Назначена подборка «${result.name}».');
    case 'rename':
      final result = await _showRenameCollectionDialog(
        context,
        initialName: name,
        currentCategory: currentCategory,
        assignMode: false,
      );
      if (result == null || !context.mounted) return;
      library.renameCollection(
        name,
        result.name,
        onlyCategory: result.onlyCategory ? currentCategory : null,
      );
      showTopToast(context, 'Подборка переименована в «${result.name}».');
    case 'add':
      await showEditTitleSheet(context, library, null, defaultCollection: name);
    case 'clear':
      final ok = await showConfirmDialog(
        context,
        title: 'Убрать подборку «$name»?',
        message:
            'Подборка будет снята у $matchingCount записей. Сами записи останутся в списке.',
        confirmLabel: 'Убрать',
      );
      if (!ok || !context.mounted) return;
      library.clearCollection(name);
      showTopToast(context, 'Подборка «$name» убрана.');
    case 'remove':
      final ok = await showConfirmDialog(
        context,
        title: 'Удалить подборку «$name»?',
        message:
            'Подборка и все $matchingCount записей в ней будут удалены без возможности восстановления.',
        confirmLabel: 'Удалить',
        destructive: true,
      );
      if (!ok || !context.mounted) return;
      library.removeCollection(name);
      showTopToast(context, 'Удалена подборка «$name».');
  }
}

Widget _sheetAction(
  BuildContext context, {
  required IconData icon,
  required String label,
  required VoidCallback onTap,
  bool destructive = false,
}) {
  final lt = context.lt;
  final color = destructive ? lt.error : lt.ink;
  return PressScale(
    downScale: 0.99,
    child: ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: Icon(icon, color: color, size: 21),
      title: Text(
        label,
        style: TextStyle(color: color, fontWeight: FontWeight.w600),
      ),
      onTap: withHaptic(onTap),
    ),
  );
}

class _RenameResult {
  const _RenameResult(this.name, this.onlyCategory);
  final String name;
  final bool onlyCategory;
}

Future<_RenameResult?> _showRenameCollectionDialog(
  BuildContext context, {
  required String initialName,
  required String currentCategory,
  required bool assignMode,
}) => showDialog<_RenameResult>(
  context: context,
  builder: (_) => _RenameCollectionDialog(
    initialName: initialName,
    currentCategory: currentCategory,
    assignMode: assignMode,
  ),
);

class _RenameCollectionDialog extends StatefulWidget {
  const _RenameCollectionDialog({
    required this.initialName,
    required this.currentCategory,
    required this.assignMode,
  });

  final String initialName;
  final String currentCategory;
  final bool assignMode;

  @override
  State<_RenameCollectionDialog> createState() =>
      _RenameCollectionDialogState();
}

class _RenameCollectionDialogState extends State<_RenameCollectionDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );
  bool _onlyCurrentCategory = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final next = _controller.text.trim();
    if (next.isEmpty) {
      setState(() => _error = 'Введи название подборки.');
      return;
    }
    Navigator.pop(context, _RenameResult(next, _onlyCurrentCategory));
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return AlertDialog(
      backgroundColor: lt.surface,
      title: Text(
        widget.assignMode ? 'Назначить подборку' : 'Переименовать подборку',
        style: TextStyle(color: lt.ink),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Название подборки',
                fillColor: lt.raised,
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _onlyCurrentCategory,
              onChanged: withHapticValue(
                (value) => setState(() => _onlyCurrentCategory = value == true),
              ),
              title: Text(
                'Только в разделе «${widget.currentCategory}»',
                style: TextStyle(color: lt.dim, fontSize: 13),
              ),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            if (_error case final err?)
              Text(err, style: TextStyle(color: lt.error, fontSize: 12.5)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: withHaptic(() => Navigator.pop(context)),
          child: const Text('Отмена'),
        ),
        PressScale(
          child: FilledButton(
            onPressed: withHaptic(_submit),
            child: const Text('Сохранить'),
          ),
        ),
      ],
    );
  }
}

/// Полупрозрачное затемнение под статус-баром: контент уходит под него, а время и значки остаются читаемыми.
class StatusBarFade extends StatelessWidget {
  const StatusBarFade({super.key});

  @override
  Widget build(BuildContext context) {
    final statusBar = MediaQuery.paddingOf(context).top;
    if (statusBar <= 0) {
      return const Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: 0,
        child: SizedBox.shrink(),
      );
    }
    final bg = context.lt.ground;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      height: statusBar + 14,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                bg.withValues(alpha: 0.9),
                bg.withValues(alpha: 0.72),
                bg.withValues(alpha: 0),
              ],
              stops: [0, statusBar / (statusBar + 14), 1],
            ),
          ),
        ),
      ),
    );
  }
}

/// Сколько места сверху занимает плавающий заголовок страницы и статус-бар.
class HeaderInset extends InheritedWidget {
  const HeaderInset({required this.top, required super.child, super.key});

  final double top;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HeaderInset>()?.top ?? 0;

  @override
  bool updateShouldNotify(HeaderInset oldWidget) => oldWidget.top != top;
}

/// Высота плашек заголовка на телефоне.
const double pageHeaderPill = 44.0;

/// Плавающий заголовок поверх прокручиваемого содержимого (как в Lettudio).
class ScrolledHeaderColumn extends StatefulWidget {
  const ScrolledHeaderColumn({
    required this.header,
    required this.body,
    super.key,
  });

  /// `scrolled`: 0 — содержимое вверху, 1 — прокручено, 2 — прокручено далеко.
  final Widget Function(ValueListenable<int> scrolled) header;
  final Widget body;

  @override
  State<ScrolledHeaderColumn> createState() => _ScrolledHeaderColumnState();
}

class _ScrolledHeaderColumnState extends State<ScrolledHeaderColumn> {
  final _scrolled = ValueNotifier(0);

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      final px = notification.metrics.pixels;
      _scrolled.value = px > 56 ? 2 : (px > 2 ? 1 : 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final body = NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: widget.body,
    );
    final status = MediaQuery.paddingOf(context).top;
    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: HeaderInset(top: status + 8 + pageHeaderPill, child: body),
          ),
          const StatusBarFade(),
          Positioned(
            left: 0,
            right: 0,
            top: status,
            child: widget.header(_scrolled),
          ),
        ],
      ),
    );
  }
}

/// Заголовок подстраницы в стиле Lettudio: отдельные скруглённые плашки поверх контента.
class LettPageHeader extends StatelessWidget {
  const LettPageHeader({
    required this.title,
    required this.scrolled,
    this.actions = const [],
    this.back = true,
    this.alwaysRaised = false,
    super.key,
  });

  final String title;
  final ValueListenable<int> scrolled;
  final List<Widget> actions;
  final bool back;
  final bool alwaysRaised;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final titleText = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w600,
        color: lt.ink,
      ),
    );
    return ValueListenableBuilder<int>(
      valueListenable: scrolled,
      builder: (context, stage, _) {
        final raised = alwaysRaised || stage > 0;
        final blur = raised && !MediaQuery.disableAnimationsOf(context);
        final raisedColor = lt.isLight
            ? lt.surface.withValues(alpha: blur ? 0.86 : 1)
            : Color.lerp(
                lt.raised,
                Colors.black,
                0.4,
              )!.withValues(alpha: blur ? 0.78 : 1);

        Widget chip(Widget child, {EdgeInsets padding = EdgeInsets.zero}) {
          Widget pill = AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            height: pageHeaderPill,
            constraints: const BoxConstraints(minWidth: pageHeaderPill),
            padding: padding,
            decoration: ShapeDecoration(
              color: raised ? raisedColor : lt.ground,
              shape: const StadiumBorder(),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              child: child,
            ),
          );
          if (blur) {
            pill = ClipRRect(
              borderRadius: BorderRadius.circular(pageHeaderPill / 2),
              child: BackdropFilter.grouped(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: pill,
              ),
            );
          }
          return pill;
        }

        final row = Row(
          children: [
            if (back) ...[
              chip(
                SizedBox.square(
                  dimension: pageHeaderPill,
                  child: BackButton(
                    color: lt.ink,
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(pageHeaderPill),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: chip(
                  titleText,
                  padding: const EdgeInsets.fromLTRB(14, 0, 18, 0),
                ),
              ),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: 6),
              chip(
                Row(mainAxisSize: MainAxisSize.min, children: actions),
                padding: const EdgeInsets.symmetric(horizontal: 2),
              ),
            ],
          ],
        );
        return AnimatedSlide(
          offset: Offset(0, stage == 2 ? -0.14 : 0),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          child: BackdropGroup(child: row),
        );
      },
    );
  }
}

class LettSubpageHeader extends StatelessWidget {
  const LettSubpageHeader({
    required this.title,
    required this.scrolled,
    this.actions = const [],
    this.back = true,
    this.alwaysRaised = false,
    super.key,
  });

  final String title;
  final ValueListenable<int> scrolled;
  final List<Widget> actions;
  final bool back;
  final bool alwaysRaised;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(lettPageGutter, 8, lettPageGutter, 0),
    child: LettPageHeader(
      title: title,
      scrolled: scrolled,
      actions: actions,
      back: back,
      alwaysRaised: alwaysRaised,
    ),
  );
}
