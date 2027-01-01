import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'haptics.dart';
import 'library.dart';
import 'local_images.dart';
import 'poster_cache.dart';
import 'profile_section.dart';
import 'themes.dart';
import 'updates.dart';

/// A page the desktop "forward" button can open again after it was closed.
/// Pages that return a result stay plain routes: nobody would receive it.
class HistoryPageRoute extends MaterialPageRoute<void> {
  HistoryPageRoute({required super.builder, this.reopenIf});

  /// Tells whether the page still has something to show.
  final bool Function()? reopenIf;

  bool get canReopen => reopenIf?.call() ?? true;

  /// A closed route cannot be pushed again, so reopening needs a new one.
  HistoryPageRoute copy() =>
      HistoryPageRoute(builder: builder, reopenIf: reopenIf);
}

/// Ctrl+V anywhere in an edit dialog pastes the cover, except while another
/// text field is focused: that field must receive the paste itself.
class CoverPasteShortcut extends StatelessWidget {
  const CoverPasteShortcut({
    required this.enabled,
    required this.coverController,
    required this.onPaste,
    required this.child,
    super.key,
  });

  static const _paste = SingleActivator(LogicalKeyboardKey.keyV, control: true);

  final bool enabled;
  final TextEditingController coverController;
  final Future<void> Function() onPaste;
  final Widget child;

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (!enabled || !_paste.accepts(event, HardwareKeyboard.instance)) {
      return KeyEventResult.ignored;
    }
    // The focus node's context is a Focus inside EditableText, not the
    // EditableText itself, so look it up among the ancestors.
    final field = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>();
    if (field != null && field.controller != coverController) {
      // Not handled here, so the default text editing shortcut still runs.
      return KeyEventResult.ignored;
    }
    unawaited(onPaste());
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKeyEvent,
    child: child,
  );
}

/// Carries desktop shell context (layout mode and shell-level navigation
/// callbacks) down to adaptive screens, headers, and modals.
class DesktopScope extends InheritedWidget {
  const DesktopScope({
    required this.enabled,
    required super.child,
    this.onOpenSignIn,
    this.onOpenSettings,
    super.key,
  });

  final bool enabled;
  final VoidCallback? onOpenSignIn;
  final VoidCallback? onOpenSettings;

  static DesktopScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesktopScope>();

  static bool isDesktop(BuildContext context) =>
      maybeOf(context)?.enabled ?? false;

  @override
  bool updateShouldNotify(DesktopScope oldWidget) =>
      enabled != oldWidget.enabled ||
      onOpenSignIn != oldWidget.onOpenSignIn ||
      onOpenSettings != oldWidget.onOpenSettings;
}

/// Единая стеклянная подложка с GPU-размытием (`BackdropFilter` + `RepaintBoundary`)
/// для меню окна, поповера LettID и контекстных меню.
class FrostedSurface extends StatelessWidget {
  const FrostedSurface({
    required this.child,
    this.radius = 18,
    this.tintColor,
    this.borderColor,
    this.shadows,
    super.key,
  });

  static const double menuRadius = 16;

  static List<BoxShadow> menuShadows(LettTheme lt) => [
    BoxShadow(
      color: Colors.black.withValues(alpha: lt.isLight ? 0.16 : 0.42),
      blurRadius: 24,
      offset: const Offset(0, 8),
    ),
  ];

  final Widget child;
  final double radius;
  final Color? tintColor;
  final Color? borderColor;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final bg = tintColor ?? lt.surface.withValues(alpha: 0.88);
    final edge = borderColor ?? lt.edge;
    final shape = BorderRadius.circular(radius);
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(borderRadius: shape, boxShadow: shadows),
        child: ClipRRect(
          borderRadius: shape,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: shape,
                border: Border.all(color: edge),
              ),
              child: Material(type: MaterialType.transparency, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a centered rounded dialog on desktop and a bottom sheet on mobile,
/// propagating [DesktopScope] across root-navigator routes.
Future<T?> showAdaptiveModal<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double maxWidth = 460,
}) {
  final scope = DesktopScope.maybeOf(context);
  final lt = context.lt;
  if (scope?.enabled == true) {
    return showDialog<T>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      builder: (dialogContext) {
        final maxHeight = MediaQuery.sizeOf(dialogContext).height * 0.86;
        return DesktopScope(
          enabled: true,
          onOpenSignIn: scope?.onOpenSignIn,
          onOpenSettings: scope?.onOpenSettings,
          child: Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 24,
            ),
            child: FrostedSurface(
              radius: 20,
              shadows: FrostedSurface.menuShadows(lt),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: maxWidth,
                  maxHeight: maxHeight,
                ),
                child: builder(dialogContext),
              ),
            ),
          ),
        );
      },
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: lt.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    constraints: BoxConstraints(maxWidth: maxWidth),
    builder: builder,
  );
}

class DesktopMenuAction<T> {
  const DesktopMenuAction({
    required this.value,
    required this.label,
    this.icon,
    this.destructive = false,
    this.checked = false,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;
  final bool checked;
  final bool dividerBefore;
}

/// Displays a frosted glass context menu anchored at [globalPosition],
/// clamped inside the window viewport.
Future<T?> showDesktopContextMenu<T>(
  BuildContext context,
  Offset globalPosition,
  List<DesktopMenuAction<T>> items, {
  double minWidth = 204,
  double maxWidth = 264,
  double maxHeight = 340,
}) {
  if (items.isEmpty) return Future<T?>.value();
  final scope = DesktopScope.maybeOf(context);
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: tr('Закрыть меню'),
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 110),
    pageBuilder: (menuContext, animation, _) {
      final lt = menuContext.lt;
      final content = _AnchoredMenu(
        anchor: globalPosition,
        animation: animation,
        child: Material(
          type: MaterialType.transparency,
          child: FrostedSurface(
            radius: FrostedSurface.menuRadius,
            shadows: FrostedSurface.menuShadows(lt),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: minWidth,
                maxWidth: maxWidth,
                maxHeight: maxHeight,
              ),
              child: IntrinsicWidth(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < items.length; i++) ...[
                        if (items[i].dividerBefore && i > 0)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Divider(height: 1, color: lt.edge),
                          ),
                        _ContextMenuRow<T>(
                          item: items[i],
                          onSelect: () =>
                              Navigator.pop(menuContext, items[i].value),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      if (scope == null) return content;
      return DesktopScope(
        enabled: scope.enabled,
        onOpenSignIn: scope.onOpenSignIn,
        onOpenSettings: scope.onOpenSettings,
        child: content,
      );
    },
    // Появление рисует [_AnchoredMenu]: меню раскрывается от кнопки,
    // а не стягивается к центру окна.
    transitionBuilder: (_, _, _, child) => child,
  );
}

class LettDropdownOption<T> {
  const LettDropdownOption({required this.value, required this.label});

  final T value;
  final String label;
}

/// Unified frosted dropdown trigger + scrollable `FrostedSurface` popup menu.
/// Высота фильтров-«таблеток» (режимы и выпадающие списки) в одной строке.
const double kFilterControlHeight = 36;

class LettFrostedDropdown<T> extends StatelessWidget {
  const LettFrostedDropdown({
    required this.label,
    required this.selectedLabel,
    required this.selectedValue,
    required this.options,
    required this.onSelected,
    this.expanded = false,
    this.minMenuWidth = 180,
    this.maxMenuWidth = 320,
    super.key,
  });

  final String label;
  final String selectedLabel;
  final T? selectedValue;
  final List<LettDropdownOption<T>> options;
  final ValueChanged<T> onSelected;
  final bool expanded;
  final double minMenuWidth;
  final double maxMenuWidth;

  Future<void> _open(BuildContext anchorContext) async {
    if (options.isEmpty) return;
    final box = anchorContext.findRenderObject() as RenderBox?;
    final origin = box != null
        ? box.localToGlobal(Offset(0, box.size.height + 6))
        : Offset.zero;
    final width = box != null
        ? box.size.width.clamp(minMenuWidth, maxMenuWidth)
        : minMenuWidth;
    final picked = await showDesktopContextMenu<T>(
      anchorContext,
      origin,
      [
        for (final item in options)
          DesktopMenuAction<T>(
            value: item.value,
            label: item.label,
            checked: item.value == selectedValue,
          ),
      ],
      minWidth: width,
      maxWidth: maxMenuWidth,
      maxHeight: 340,
    );
    if (picked != null) {
      LettHaptics.tap();
      onSelected(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final radius = expanded ? 14.0 : 999.0;
    return Tooltip(
      message: label,
      child: PressScale(
        child: Builder(
          builder: (anchorContext) => Material(
            color: lt.surface,
            borderRadius: BorderRadius.circular(radius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => unawaited(_open(anchorContext)),
              borderRadius: BorderRadius.circular(radius),
              hoverColor: lt.hover,
              child: Container(
                width: expanded ? double.infinity : null,
                height: expanded ? null : kFilterControlHeight,
                padding: EdgeInsets.symmetric(
                  horizontal: expanded ? 16 : 14,
                  vertical: expanded ? 12 : 0,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: lt.edge),
                ),
                child: Row(
                  mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
                  children: [
                    if (expanded)
                      Expanded(
                        child: Text(
                          selectedLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: lt.ink,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      )
                    else
                      Text(
                        selectedLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: lt.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    const SizedBox(width: 4),
                    Icon(Icons.expand_more_rounded, size: 17, color: lt.dim),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ставит меню у точки [anchor] (с переворотом у краёв окна) и рисует
/// его появление: проявление и раскрытие от кромки, обращённой к кнопке.
class _AnchoredMenu extends SingleChildRenderObjectWidget {
  const _AnchoredMenu({
    required this.anchor,
    required this.animation,
    super.child,
  });

  final Offset anchor;
  final Animation<double> animation;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAnchoredMenu(anchor, animation);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAnchoredMenu renderObject,
  ) {
    renderObject
      ..anchor = anchor
      ..animation = animation;
  }
}

class _RenderAnchoredMenu extends RenderShiftedBox {
  _RenderAnchoredMenu(this._anchor, this._animation) : super(null);

  static const double _margin = 8;

  Offset _anchor;
  set anchor(Offset value) {
    if (value == _anchor) return;
    _anchor = value;
    markNeedsLayout();
  }

  Animation<double> _animation;
  set animation(Animation<double> value) {
    if (value == _animation) return;
    if (attached) _animation.removeListener(markNeedsPaint);
    _animation = value;
    if (attached) _animation.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _animation.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final child = this.child;
    if (child == null) return;
    child.layout(
      BoxConstraints.loose(
        Size(
          (size.width - 16).clamp(120.0, double.infinity),
          (size.height - 16).clamp(120.0, double.infinity),
        ),
      ),
      parentUsesSize: true,
    );
    final childSize = child.size;
    var dx = _anchor.dx;
    var dy = _anchor.dy;
    if (dx + childSize.width > size.width - _margin) {
      dx = _anchor.dx - childSize.width;
    }
    if (dy + childSize.height > size.height - _margin) {
      dy = _anchor.dy - childSize.height;
    }
    final maxX = (size.width - childSize.width - _margin).clamp(
      _margin,
      double.infinity,
    );
    final maxY = (size.height - childSize.height - _margin).clamp(
      _margin,
      double.infinity,
    );
    (child.parentData! as BoxParentData).offset = Offset(
      dx.clamp(_margin, maxX),
      dy.clamp(_margin, maxY),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final t = Curves.easeOutCubic.transform(_animation.value.clamp(0.0, 1.0));
    if (t >= 1) {
      super.paint(context, offset);
      return;
    }
    if (t <= 0) return;
    final rect = (child.parentData! as BoxParentData).offset & child.size;
    // Точка роста — на кромке меню, ближайшей к кнопке: меню под кнопкой
    // раскрывается вниз от верхнего края, над ней — вверх от нижнего.
    final origin = Offset(
      _anchor.dx.clamp(rect.left, rect.right),
      _anchor.dy <= rect.center.dy ? rect.top : rect.bottom,
    );
    final scaleX = 0.97 + 0.03 * t;
    final scaleY = 0.86 + 0.14 * t;
    final transform = Matrix4.identity()
      ..translateByDouble(origin.dx, origin.dy, 0, 1)
      ..scaleByDouble(scaleX, scaleY, 1, 1)
      ..translateByDouble(-origin.dx, -origin.dy, 0, 1);
    context.pushOpacity(offset, (t * 255).round(), (opacityContext, o) {
      opacityContext.pushTransform(
        needsCompositing,
        o,
        transform,
        (transformContext, p) => super.paint(transformContext, p),
      );
    });
  }
}

class _ContextMenuRow<T> extends StatelessWidget {
  const _ContextMenuRow({required this.item, required this.onSelect});

  final DesktopMenuAction<T> item;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final fg = item.destructive ? lt.error : lt.ink;
    final iconColor = item.destructive
        ? lt.error
        : (item.checked ? lt.accent : lt.dim);
    return PressScale(
      downScale: 0.98,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onSelect,
          borderRadius: BorderRadius.circular(10),
          hoverColor: item.destructive
              ? lt.error.withValues(alpha: 0.14)
              : lt.hover,
          child: SizedBox(
            height: 34,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  if (item.icon != null) ...[
                    Icon(item.icon, size: 16, color: iconColor),
                    const SizedBox(width: 9),
                  ],
                  Expanded(
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (item.checked) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.check_rounded, size: 15, color: lt.accent),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Wraps any child with a subtle tactile press-scale animation without
/// competing in the gesture arena.
/// Заливка строки, пока по ней держат палец (или кнопку мыши): показывает,
/// что долгое нажатие откроет меню. Прокрутка (сдвиг пальца) её снимает.
class PressFill extends StatefulWidget {
  const PressFill({
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(10)),
    super.key,
  });

  final Widget child;
  final BorderRadius borderRadius;

  @override
  State<PressFill> createState() => _PressFillState();
}

class _PressFillState extends State<PressFill> {
  bool _pressed = false;
  Offset? _down;
  Timer? _delay;

  void _set(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  void _release() {
    _delay?.cancel();
    _down = null;
    _set(false);
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isPointerPlatform(Theme.of(context).platform)) return widget.child;
    final lt = context.lt;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _down = e.position;
        _delay?.cancel();
        // Короткая задержка, чтобы не мигать при обычной прокрутке.
        _delay = Timer(const Duration(milliseconds: 70), () => _set(true));
      },
      onPointerMove: (e) {
        final start = _down;
        if (start != null && (e.position - start).distance > 12) _release();
      },
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: _pressed ? lt.hover : Colors.transparent,
          borderRadius: widget.borderRadius,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Лёгкое «проседание» кнопки под пальцем. На ПК не применяется.
class PressScale extends StatefulWidget {
  const PressScale({
    required this.child,
    this.downScale = 0.97,
    this.enabled = true,
    super.key,
  });

  static const double menuRadius = 16;

  static List<BoxShadow> menuShadows(LettTheme lt) => [
    BoxShadow(
      color: Colors.black.withValues(alpha: lt.isLight ? 0.16 : 0.42),
      blurRadius: 24,
      offset: const Offset(0, 8),
    ),
  ];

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
  Widget build(BuildContext context) {
    if (isPointerPlatform(Theme.of(context).platform)) return widget.child;
    return Listener(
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
}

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
      minimum: const EdgeInsets.symmetric(horizontal: kPageGutter),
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
                onTap: () {
                  LettHaptics.tap();
                  onSelected(index);
                },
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
                            tr(label),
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
  return trSequelDaysLeft(days);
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
  String? confirmLabel,
  bool destructive = false,
}) async {
  final lt = context.lt;
  final desktop = DesktopScope.isDesktop(context);
  final resolvedConfirmLabel = confirmLabel ?? tr('Подтвердить');
  final result = await showDialog<bool>(
    context: context,
    barrierColor: desktop ? Colors.black.withValues(alpha: 0.34) : null,
    builder: (dialogContext) {
      final buttons = <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(tr('Отмена')),
        ),
        PressScale(
          child: FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: lt.error,
                    foregroundColor: lt.darkInk,
                  )
                : null,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(resolvedConfirmLabel),
          ),
        ),
      ];
      if (desktop) {
        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: FrostedSurface(
            radius: 20,
            shadows: FrostedSurface.menuShadows(lt),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: lt.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (message != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        message,
                        style: TextStyle(color: lt.dim, fontSize: 13.5),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        buttons[0],
                        const SizedBox(width: 8),
                        buttons[1],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
      return AlertDialog(
        backgroundColor: lt.surface,
        title: Text(title, style: TextStyle(color: lt.ink)),
        content: message == null
            ? null
            : Text(message, style: TextStyle(color: lt.dim)),
        actions: buttons,
      );
    },
  );
  return result ?? false;
}

class LettSectionLabel extends StatelessWidget {
  const LettSectionLabel(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kTextInset, vertical: 8),
    child: Text(title.toUpperCase(), style: context.lt.sectionLabelStyle),
  );
}

/// Подпись с версией внизу экранов «Ещё» и «Настройки».
class AppVersionFooter extends StatelessWidget {
  const AppVersionFooter({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Text(
      'LettList $kAppVersion',
      textAlign: TextAlign.center,
      style: TextStyle(color: context.lt.quiet, fontSize: 12.5),
    ),
  );
}

class MoreMenu extends StatelessWidget {
  const MoreMenu({
    required this.library,
    required this.onOpenBridge,
    super.key,
  });

  final MobileLibrary library;
  final VoidCallback onOpenBridge;

  Future<void> _showLanguagePicker(BuildContext context) {
    final options = <(String, String)>[
      ('ru', 'Русский'),
      ('uk', 'Українська'),
      ('en', 'English'),
      ('system', tr('Системный')),
    ];
    // Как в Lettudio: заголовки секций мелкими заглавными, под каждым — панель.
    // Вибрация — ползунок силы с подписью выбранного уровня, язык — строка
    // «Язык интерфейса» с выпадающим списком.
    return showAdaptiveModal<void>(
      context,
      maxWidth: 420,
      builder: (sheetContext) => ListenableBuilder(
        listenable: library,
        builder: (sheetContext, _) {
          final lt = sheetContext.lt;
          final desktop = DesktopScope.isDesktop(sheetContext);
          Widget sectionHeader(String text) => Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Text(
              text.toUpperCase(),
              style: TextStyle(
                color: lt.dim,
                fontSize: 12,
                letterSpacing: 1.2,
              ),
            ),
          );
          Widget panel({required Widget child, EdgeInsets? padding}) =>
              Container(
                padding: padding ?? const EdgeInsets.fromLTRB(16, 10, 8, 6),
                decoration: BoxDecoration(
                  color: lt.raised,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: child,
              );
          final levelIndex = LettHaptics.levels
              .indexOf(library.vibration)
              .clamp(0, LettHaptics.levels.length - 1);
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(16, desktop ? 18 : 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!desktop) ...[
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
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                    child: Text(
                      trLanguageAndVibration(),
                      style: TextStyle(
                        color: lt.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (!desktop) ...[
                    sectionHeader(trVibrationTitle()),
                    panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  trVibrationStrength(),
                                  style: TextStyle(color: lt.ink),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Text(
                                  trVibrationName(library.vibration),
                                  style: TextStyle(
                                    color: lt.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            key: const ValueKey('vibration-slider'),
                            value: levelIndex.toDouble(),
                            min: 0,
                            max: (LettHaptics.levels.length - 1).toDouble(),
                            divisions: LettHaptics.levels.length - 1,
                            label: trVibrationName(library.vibration),
                            onChanged: (v) {
                              final level = LettHaptics.levels[v.round()];
                              if (level == library.vibration) return;
                              library.setVibration(level);
                              LettHaptics.tap(); // сразу почувствовать силу
                            },
                          ),
                          Row(
                            children: [
                              for (final level in LettHaptics.levels)
                                Expanded(
                                  child: InkWell(
                                    key: ValueKey('vibration-$level'),
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () {
                                      library.setVibration(level);
                                      LettHaptics.tap();
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      child: Text(
                                        trVibrationName(level),
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: library.vibration == level
                                              ? lt.accent
                                              : lt.dim,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: Text(
                        trVibrationHint(),
                        style: TextStyle(color: lt.dim, fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  sectionHeader(tr('Язык')),
                  panel(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              tr('Язык интерфейса'),
                              style: TextStyle(color: lt.ink),
                            ),
                          ),
                          LettFrostedDropdown<String>(
                            key: const ValueKey('language-dropdown'),
                            label: tr('Язык интерфейса'),
                            selectedValue: library.language,
                            selectedLabel: options
                                .firstWhere(
                                  (o) => o.$1 == library.language,
                                  orElse: () => options.first,
                                )
                                .$2,
                            options: [
                              for (final (code, label) in options)
                                LettDropdownOption(value: code, label: label),
                            ],
                            onSelected: (code) {
                              LettHaptics.tap();
                              library.setLanguage(code);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([library, updater]),
    builder: (context, _) {
      final lt = context.lt;
      final profileSubtitle = library.hubConnected
          ? (library.profileName.isNotEmpty
                ? library.profileName
                : (library.profileHandle.isNotEmpty
                      ? '@${library.profileHandle}'
                      : tr('Подключено')))
          : tr('Войти');
      final actions =
          <(bool, IconData, String, String?, VoidCallback)>[
            (
              true,
              Icons.person_outline_rounded,
              tr('Профиль'),
              profileSubtitle,
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      ProfilePage(library: library, onOpenBridge: onOpenBridge),
                ),
              ),
            ),
            (
              false,
              Icons.palette_outlined,
              tr('Темы'),
              tr(themeById(library.themeId).name),
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => ThemesPage(library: library)),
              ),
            ),
            (
              false,
              Icons.language_rounded,
              trLanguageAndVibration(),
              '${trLanguageModeName(library.language)} · '
                  '${trVibrationTitle().toLowerCase()}: '
                  '${trVibrationName(library.vibration).toLowerCase()}',
              () => unawaited(_showLanguagePicker(context)),
            ),
            (
              false,
              Icons.system_update_rounded,
              tr('Обновления'),
              updatesMenuSubtitle(updater),
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const UpdatesPage()),
              ),
            ),
          ];
      final avatar = library.profileAvatarBytes;
      final profileLabel = library.profileName.isNotEmpty
          ? library.profileName
          : (library.profileHandle.isNotEmpty ? library.profileHandle : 'LL');
      return ScrolledHeaderColumn(
        key: const ValueKey('mobile-tab-more'),
        header: (scrolled) => LettSubpageHeader(
          title: tr('Ещё'),
          scrolled: scrolled,
          back: false,
        ),
        body: Builder(
          builder: (scrollContext) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              kPageGutter,
              10 + HeaderInset.of(scrollContext),
              kPageGutter,
              18,
            ),
            children: [
              Material(
                color: lt.surface,
                borderRadius: BorderRadius.circular(28),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (
                          index,
                          (isProfile, icon, label, subtitle, open),
                        )
                        in actions.indexed) ...[
                      if (index > 0)
                        Divider(
                          height: 1,
                          thickness: 1,
                          indent: 16,
                          endIndent: 16,
                          color: lt.edge.withValues(alpha: 0.45),
                        ),
                      ListTile(
                        minTileHeight: 64,
                        leading: isProfile && avatar != null
                            ? CircleAvatar(
                                radius: 13,
                                backgroundImage: MemoryImage(avatar),
                              )
                            : isProfile && library.hubConnected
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
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: lt.dim,
                        ),
                        onTap: open,
                      ),
                    ],
                  ],
                ),
              ),
              const AppVersionFooter(),
            ],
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
            onTap: () => library.setTheme(preset.id),
          );
        },
      );

      return Scaffold(
        body: ScrolledHeaderColumn(
          header: (scrolled) =>
              LettSubpageHeader(title: tr('Темы'), scrolled: scrolled),
          body: Builder(
            builder: (context) => CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    kPageGutter,
                    10 + HeaderInset.of(context),
                    kPageGutter,
                    0,
                  ),
                  sliver: grid(0, previewCount),
                ),
                if (extraCount > 0) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: kPageGutter,
                        vertical: 12,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: () => setState(() => _showAll = !_showAll),
                          icon: Icon(
                            _showAll
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                          ),
                          label: Text(_showAll ? tr('Свернуть') : tr('Все темы')),
                        ),
                      ),
                    ),
                  ),
                  if (_showAll)
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: kPageGutter,
                      ),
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
          onTap: onTap,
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
                        tr(preset.name),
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
      if (context.mounted) {
        showTopToast(context, tr('Дата продолжения убрана.'));
      }
      return;
    }
    final local = DateTime(picked.year, picked.month, picked.day, 10);
    library.setSequelDate(titleId, ticks(local));
    unawaited(_requestAlertsPermission());
    if (sheetContext.mounted) Navigator.pop(sheetContext);
    if (context.mounted) {
      showTopToast(
        context,
        trReminderAboutSequel(formatShortDate(local)),
      );
    }
  }

  await showAdaptiveModal<void>(
    context,
    maxWidth: 460,
    builder: (sheetContext) {
      final lt = sheetContext.lt;
      final desktop = DesktopScope.isDesktop(sheetContext);
      final now = DateTime.now();
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          desktop ? 20 : 14,
          20,
          20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!desktop) ...[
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
            ],
            Text(
              tr('Продолжение тайтла'),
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
              tr('Укажите дату выхода продолжения — приложение напомнит за 3 дня до неё.'),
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
                  label: tr('Через неделю'),
                  onTap: () =>
                      applyDate(sheetContext, now.add(const Duration(days: 7))),
                ),
                _quickPill(
                  sheetContext,
                  label: tr('Через месяц'),
                  onTap: () => applyDate(
                    sheetContext,
                    DateTime(now.year, now.month + 1, now.day),
                  ),
                ),
                _quickPill(
                  sheetContext,
                  label: tr('Через 3 месяца'),
                  onTap: () => applyDate(
                    sheetContext,
                    DateTime(now.year, now.month + 3, now.day),
                  ),
                ),
                _quickPill(
                  sheetContext,
                  label: tr('Выбрать дату…'),
                  emphasized: true,
                  icon: Icons.calendar_today_rounded,
                  onTap: () async {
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
                  },
                ),
                if (currentDate != null)
                  _quickPill(
                    sheetContext,
                    label: tr('Убрать дату'),
                    destructive: true,
                    onTap: () => applyDate(sheetContext, null),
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
        onTap: onTap,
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
  final saved = await showAdaptiveModal<Fields>(
    context,
    maxWidth: 480,
    builder: (_) =>
        _EditTitleSheet(title: title, defaultCollection: defaultCollection),
  );
  if (saved == null) return null;
  library.putTitle(saved);
  if (context.mounted) {
    showTopToast(
      context,
      title == null ? tr('Запись добавлена.') : tr('Карточка обновлена.'),
    );
  }
  return saved;
}

Future<Fields?> showAddWatchedTitleSheet(
  BuildContext context,
  MobileLibrary library,
) async {
  final saved = await showAdaptiveModal<Fields>(
    context,
    maxWidth: 500,
    builder: (_) => _EditTitleSheet(
      library: library,
      defaultCollection: 'просмотренное',
      retroactiveWatched: true,
    ),
  );
  if (saved == null) return null;
  final retroEpisodes = (saved['_retroEpisodes'] as int?) ?? 0;
  final retroMinutes = (saved['_retroMinutes'] as int?) ?? 0;
  final countInStats = saved['_retroCountInStats'] == true;
  final clean = Map<String, dynamic>.of(saved)
    ..remove('_retroEpisodes')
    ..remove('_retroMinutes')
    ..remove('_retroCountInStats');
  library.putTitleWithStatus(clean, 'done');
  if (countInStats && (retroEpisodes > 0 || retroMinutes > 0)) {
    final at = parseWatchedDate(clean['WatchedDate'] as String?) ?? DateTime.now();
    library.recordRetroactiveWatch(
      title: clean,
      at: at,
      episodesCount: retroEpisodes,
      totalMinutes: retroMinutes,
      populateEpisodes: true,
    );
  } else if (retroEpisodes > 0) {
    library.populateRetroactiveEpisodes(
      title: clean,
      episodesCount: retroEpisodes,
      totalMinutes: retroMinutes,
      notify: true,
    );
  }
  if (context.mounted) {
    showTopToast(context, tr('Просмотренный тайтл добавлен.'));
  }
  return clean;
}

class _EditTitleSheet extends StatefulWidget {
  const _EditTitleSheet({
    this.title,
    this.library,
    this.defaultCollection,
    this.retroactiveWatched = false,
  });

  final Fields? title;
  final MobileLibrary? library;
  final String? defaultCollection;
  final bool retroactiveWatched;

  @override
  State<_EditTitleSheet> createState() => _EditTitleSheetState();
}

class _EditTitleSheetState extends State<_EditTitleSheet> {
  static const List<String> _kinds = [
    'Аниме',
    'Анимация',
    'Сериал',
    'Фильм',
    'Манга',
    'Ранобэ',
  ];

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
  late final TextEditingController _watchedDate = TextEditingController(
    text: widget.title?['WatchedDate'] as String? ?? '',
  );
  late final TextEditingController _rating = TextEditingController(
    text: () {
      final raw = widget.title?['Rating'];
      if (raw is! num || raw.isNaN || !raw.isFinite) return '';
      return formatRating(raw.toDouble());
    }(),
  );
  late final TextEditingController _notes = TextEditingController(
    text: widget.title?['Notes'] as String? ?? '',
  );
  late final TextEditingController _episodesCount = TextEditingController();
  late final TextEditingController _totalMinutes = TextEditingController();
  bool _countInStats = true;
  bool _autofilling = false;
  String? _autofillNote;
  String? _autofillYear;
  int? _autofillCatalogId;
  String? _autofillCatalogUrl;
  late String _kind = () {
    final k = widget.title?['Kind'] as String?;
    if (k != null && _kinds.contains(k)) return k;
    return 'Аниме';
  }();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _poster.dispose();
    _source.dispose();
    _collection.dispose();
    _watchedDate.dispose();
    _rating.dispose();
    _episodesCount.dispose();
    _totalMinutes.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final poster = _poster.text.trim();
    final source = _source.text.trim();
    final collection = _collection.text.trim();
    final watchedDate = _watchedDate.text.trim();
    final rawRating = _rating.text.trim().replaceAll(',', '.');
    final notes = _notes.text.trim();

    if (name.isEmpty) {
      setState(() => _error = tr('Введи название тайтла.'));
      return;
    }
    if (poster.isNotEmpty &&
        !_isValidHttpUrl(poster) &&
        !LocalImageStore.isLocalUri(poster)) {
      setState(
        () => _error = tr(
          'Обложка должна быть ссылкой http(s):// или локальным файлом.',
        ),
      );
      return;
    }
    if (source.isNotEmpty && !_isValidHttpUrl(source)) {
      setState(
        () => _error = tr(
          'Ссылка на страницу должна быть http:// или https://.',
        ),
      );
      return;
    }
    double? parsedRating;
    if (rawRating.isNotEmpty) {
      final value = double.tryParse(rawRating);
      if (value == null ||
          value.isNaN ||
          !value.isFinite ||
          value < 0 ||
          value > 10) {
        setState(
          () => _error = tr('Оценка должна быть числом от 0 до 10.'),
        );
        return;
      }
      parsedRating = (value * 10).round() / 10.0;
    }

    var retroEpisodes = 0;
    var retroMinutes = 0;
    if (widget.retroactiveWatched) {
      final rawEp = _episodesCount.text.trim();
      final rawMin = _totalMinutes.text.trim();
      if (rawEp.isNotEmpty) {
        final v = int.tryParse(rawEp);
        if (v == null || v < 0 || v > 10000) {
          setState(() => _error = tr('Укажи корректное число серий.'));
          return;
        }
        retroEpisodes = v;
      }
      if (rawMin.isNotEmpty) {
        final v = int.tryParse(rawMin);
        if (v == null || v < 0 || v > 500000) {
          setState(() => _error = tr('Укажи корректное число минут.'));
          return;
        }
        retroMinutes = v;
      }
    }

    final base = widget.title ?? newTitle(name);
    final result = <String, dynamic>{
      ...base,
      'Name': name,
      'Kind': widget.retroactiveWatched || widget.title == null
          ? _kind
          : (base['Kind'] ?? _kind),
      if (_autofillYear != null &&
          ((base['Year'] as String?)?.trim().isEmpty ?? true))
        'Year': _autofillYear,
      if (_autofillCatalogId != null &&
          ((base['CatalogId'] as num?)?.toInt() ?? 0) == 0)
        'CatalogId': _autofillCatalogId,
      if (_autofillCatalogUrl != null &&
          ((base['CatalogUrl'] as String?)?.trim().isEmpty ?? true))
        'CatalogUrl': _autofillCatalogUrl,
      'Poster': poster.isEmpty ? null : poster,
      'SourceUrl': source.isEmpty ? null : source,
      'Collection': collection.isEmpty ? null : collection,
      'WatchedDate': watchedDate.isEmpty ? null : watchedDate,
      'Notes': notes.isEmpty ? null : notes,
      if (widget.retroactiveWatched) '_retroEpisodes': retroEpisodes,
      if (widget.retroactiveWatched) '_retroMinutes': retroMinutes,
      if (widget.retroactiveWatched) '_retroCountInStats': _countInStats,
    };
    if (parsedRating == null) {
      result.remove('Rating');
    } else {
      result['Rating'] = parsedRating;
    }
    Navigator.pop(context, result);
  }

  Future<void> _pickWatchedDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(1990),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    final dd = picked.day.toString().padLeft(2, '0');
    final mm = picked.month.toString().padLeft(2, '0');
    _watchedDate.text = '$dd.$mm.${picked.year}';
    setState(() => _error = null);
  }

  Future<void> _pickPosterFile() async {
    final bytes = await LocalImageStore.pickImageBytes();
    if (bytes == null || !mounted) return;
    final savedUri = await LocalImageStore.saveBytes(bytes, bucket: 'covers');
    if (!mounted) return;
    if (savedUri == null) {
      setState(
        () => _error = tr('Поддерживаются PNG, JPEG, WebP или BMP до 10 МБ.'),
      );
      return;
    }
    _poster.text = savedUri;
    setState(() => _error = null);
  }

  Future<void> _pastePosterClipboard() async {
    final bytes = await LocalImageStore.readClipboardImageBytes();
    if (bytes != null) {
      final savedUri = await LocalImageStore.saveBytes(bytes, bucket: 'covers');
      if (!mounted) return;
      if (savedUri != null) {
        _poster.text = savedUri;
        setState(() => _error = null);
        return;
      }
    }
    final clip = await Clipboard.getData('text/plain');
    final text = clip?.text?.trim() ?? '';
    if (!mounted) return;
    if (_isValidHttpUrl(text)) {
      _poster.text = text;
      setState(() => _error = null);
      return;
    }
    setState(
      () => _error = tr('В буфере нет изображения или ссылки http(s)://.'),
    );
  }

  Future<void> _autofillFromCatalog() async {
    final lib = widget.library;
    if (lib == null || _autofilling) return;
    final name = _name.text.trim();
    if (name.length < 2) {
      setState(() => _autofillNote = tr('Сначала введи название тайтла.'));
      return;
    }
    setState(() {
      _autofilling = true;
      _autofillNote = null;
      _error = null;
    });
    try {
      final res = await lib.lookupCatalogMetadata(name, kind: _kind);
      if (!mounted) return;
      if (res == null) {
        setState(
          () => _autofillNote = tr(
            'Ничего не нашлось — проверь название или заполни вручную.',
          ),
        );
        return;
      }
      if (_poster.text.trim().isEmpty && res.poster != null) {
        _poster.text = res.poster!;
      }
      if (_source.text.trim().isEmpty && res.catalogUrl != null) {
        _source.text = res.catalogUrl!;
      }
      if (res.episodes > 0) {
        _episodesCount.text = '${res.episodes}';
        if (res.durationMinutes > 0) {
          _totalMinutes.text = '${res.episodes * res.durationMinutes}';
        }
      }
      _autofillYear = res.year;
      _autofillCatalogId = res.catalogId;
      _autofillCatalogUrl = res.catalogUrl;
      final totalMins = res.episodes * res.durationMinutes;
      setState(() {
        _autofillNote = trAutofillFound(
          res.source,
          res.name,
          res.episodes,
          totalMins,
        );
      });
    } catch (_) {
      if (mounted) {
        setState(() => _autofillNote = tr('Каталог временно недоступен.'));
      }
    } finally {
      if (mounted) setState(() => _autofilling = false);
    }
  }

  Widget _fieldLabel(LettTheme lt, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      label,
      style: TextStyle(
        color: lt.dim,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  InputDecoration _compactInput(LettTheme lt, String hint) => InputDecoration(
    hintText: hint,
    filled: true,
    fillColor: lt.raised,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: lt.edge),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: lt.edge),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: lt.accent, width: 1.4),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final desktop = DesktopScope.isDesktop(context);
    final previewUrl = _poster.text.trim();
    final hasValidPoster =
        _isValidHttpUrl(previewUrl) || LocalImageStore.isLocalUri(previewUrl);
    return CoverPasteShortcut(
      enabled: desktop,
      coverController: _poster,
      onPaste: _pastePosterClipboard,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          desktop ? 24 : 20,
          desktop ? 18 : 14,
          desktop ? 24 : 20,
          18 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!desktop) ...[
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
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.retroactiveWatched
                        ? tr('Просмотренный тайтл')
                        : (widget.title == null
                              ? tr('Новая запись')
                              : tr('Редактировать тайтл')),
                    style: TextStyle(
                      color: lt.ink,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                PressScale(
                  child: IconButton(
                    tooltip: tr('Закрыть'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: lt.dim, size: 20),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _fieldLabel(lt, tr('Название')),
                    TextField(
                      controller: _name,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: _compactInput(lt, tr('Название тайтла')),
                    ),
                    if (widget.retroactiveWatched &&
                        widget.library != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: PressScale(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 34),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              shape: const StadiumBorder(),
                              textStyle: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            onPressed: _autofilling
                                ? null
                                : _autofillFromCatalog,
                            icon: _autofilling
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 16,
                                  ),
                            label: Text(tr('Заполнить автоматически')),
                          ),
                        ),
                      ),
                      if (_autofillNote != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _autofillNote!,
                          style: TextStyle(color: lt.dim, fontSize: 12),
                        ),
                      ],
                    ],
                    const SizedBox(height: 10),
                    _fieldLabel(lt, tr('Обложка')),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CachedPoster(
                          url: hasValidPoster ? previewUrl : null,
                          width: 48,
                          height: 66,
                          radius: 10,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                controller: _poster,
                                keyboardType: TextInputType.url,
                                onChanged: (_) => setState(() => _error = null),
                                style: TextStyle(color: lt.ink, fontSize: 13),
                                decoration: _compactInput(
                                  lt,
                                  tr('Ссылка https://... или локальный файл'),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  PressScale(
                                    child: OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(0, 32),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        shape: const StadiumBorder(),
                                        textStyle: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      onPressed: _pickPosterFile,
                                      child: Text(tr('Выбрать файл…')),
                                    ),
                                  ),
                                  if (desktop)
                                    PressScale(
                                      child: OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(0, 32),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 6,
                                          ),
                                          shape: const StadiumBorder(),
                                          textStyle: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        onPressed: _pastePosterClipboard,
                                        child: Text(tr('Вставить')),
                                      ),
                                    ),
                                  if (previewUrl.isNotEmpty)
                                    PressScale(
                                      child: TextButton(
                                        style: TextButton.styleFrom(
                                          minimumSize: const Size(0, 32),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          textStyle: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        onPressed: () {
                                          _poster.clear();
                                          setState(() => _error = null);
                                        },
                                        child: Text(tr('Убрать')),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _fieldLabel(lt, tr('Ссылка на страницу')),
                    TextField(
                      controller: _source,
                      keyboardType: TextInputType.url,
                      decoration: _compactInput(lt, 'https://...'),
                    ),
                    const SizedBox(height: 10),
                    _fieldLabel(lt, tr('Подборка')),
                    TextField(
                      controller: _collection,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: _compactInput(lt, tr('Например: очередь')),
                    ),
                    if (widget.retroactiveWatched || widget.title == null) ...[
                      const SizedBox(height: 10),
                      _fieldLabel(lt, tr('Тип')),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final kind in _kinds)
                            ChoiceChip(
                              label: Text(tr(kind)),
                              selected: _kind == kind,
                              onSelected: (selected) {
                                if (selected) setState(() => _kind = kind);
                              },
                            ),
                        ],
                      ),
                    ],
                    if (widget.retroactiveWatched || widget.title != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _fieldLabel(lt, tr('Дата просмотра')),
                                TextField(
                                  controller: _watchedDate,
                                  decoration:
                                      _compactInput(
                                        lt,
                                        tr('15.12.2026 или до марта 2019'),
                                      ).copyWith(
                                        suffixIcon: IconButton(
                                          tooltip: tr('Выбрать дату'),
                                          onPressed: _pickWatchedDate,
                                          icon: Icon(
                                            Icons.calendar_today_rounded,
                                            size: 16,
                                            color: lt.dim,
                                          ),
                                        ),
                                      ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _fieldLabel(lt, tr('Оценка (0–10)')),
                                TextField(
                                  controller: _rating,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  onChanged: (_) =>
                                      setState(() => _error = null),
                                  decoration: _compactInput(
                                    lt,
                                    tr('Например 8.5'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (widget.retroactiveWatched) ...[
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _fieldLabel(lt, tr('Серии (необязательно)')),
                                TextField(
                                  controller: _episodesCount,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) =>
                                      setState(() => _error = null),
                                  decoration: _compactInput(
                                    lt,
                                    tr('Например 12'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _fieldLabel(
                                  lt,
                                  tr('Минуты всего (необязательно)'),
                                ),
                                TextField(
                                  controller: _totalMinutes,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) =>
                                      setState(() => _error = null),
                                  decoration: _compactInput(
                                    lt,
                                    tr('Например 288'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () =>
                            setState(() => _countInStats = !_countInStats),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 22,
                                height: 22,
                                child: Checkbox(
                                  value: _countInStats,
                                  onChanged: (v) =>
                                      setState(() => _countInStats = v == true),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  tr('Зачесть в статистику на дату просмотра'),
                                  style: TextStyle(color: lt.dim, fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    _fieldLabel(lt, tr('Заметки')),
                    TextField(
                      controller: _notes,
                      minLines: 2,
                      maxLines: 3,
                      maxLength: 4000,
                      decoration: _compactInput(
                        lt,
                        tr('Заметки к тайтлу…'),
                      ).copyWith(counterText: ''),
                    ),
                  ],
                ),
              ),
            ),
            if (_error case final err?) ...[
              const SizedBox(height: 8),
              Text(err, style: TextStyle(color: lt.error, fontSize: 13)),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('Отмена')),
                ),
                const SizedBox(width: 8),
                PressScale(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 11,
                      ),
                    ),
                    onPressed: _save,
                    icon: const Icon(Icons.check_rounded, size: 17),
                    label: Text(tr('Сохранить')),
                  ),
                ),
              ],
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

  final action = await showAdaptiveModal<String>(
    context,
    maxWidth: 440,
    builder: (sheetContext) {
      final lt = sheetContext.lt;
      final desktop = DesktopScope.isDesktop(sheetContext);
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, desktop ? 18 : 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!desktop) ...[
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
              ],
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
                            isUnnamed ? tr('Без подборки') : name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: lt.ink,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            trFolderCountLabel(matchingCount),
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
                  label: tr('Назначить подборку'),
                  onTap: () => Navigator.pop(sheetContext, 'assign'),
                )
              else ...[
                _sheetAction(
                  sheetContext,
                  icon: Icons.drive_file_rename_outline_rounded,
                  label: tr('Переименовать подборку'),
                  onTap: () => Navigator.pop(sheetContext, 'rename'),
                ),
                _sheetAction(
                  sheetContext,
                  icon: Icons.add_rounded,
                  label: tr('Добавить запись в подборку'),
                  onTap: () => Navigator.pop(sheetContext, 'add'),
                ),
                _sheetAction(
                  sheetContext,
                  icon: Icons.folder_off_outlined,
                  label: tr('Убрать подборку'),
                  onTap: () => Navigator.pop(sheetContext, 'clear'),
                ),
                _sheetAction(
                  sheetContext,
                  icon: Icons.delete_outline_rounded,
                  label: tr('Удалить подборку и записи'),
                  destructive: true,
                  onTap: () => Navigator.pop(sheetContext, 'remove'),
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
      showTopToast(context, trAssignedFolderToast(result.name));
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
      showTopToast(context, trRenamedFolderToast(result.name));
    case 'add':
      await showEditTitleSheet(context, library, null, defaultCollection: name);
    case 'clear':
      final ok = await showConfirmDialog(
        context,
        title: trClearFolderConfirmTitle(name),
        message: trClearFolderConfirmBody(matchingCount),
        confirmLabel: tr('Убрать'),
      );
      if (!ok || !context.mounted) return;
      library.clearCollection(name);
      showTopToast(context, trClearFolderDone(name));
    case 'remove':
      final ok = await showConfirmDialog(
        context,
        title: trDeleteFolderConfirmTitle(name),
        message: trDeleteFolderConfirmBody(matchingCount),
        confirmLabel: tr('Удалить'),
        destructive: true,
      );
      if (!ok || !context.mounted) return;
      library.removeCollection(name);
      showTopToast(context, trDeleteFolderDone(name));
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
      onTap: onTap,
    ),
  );
}

/// Значение фильтра подборок «Без подборки» (не может совпасть с именем).
const String kNoCollectionFilter = '\u0000none';

/// Выбор подборки для одного тайтла: существующие подборки того же раздела,
/// «Без подборки» и «Новая подборка…».
Future<void> showTitleCollectionPicker(
  BuildContext context,
  MobileLibrary library,
  Fields title,
) async {
  final titleId = title['Id'] as String?;
  if (titleId == null) return;
  final current = (title['Collection'] as String? ?? '').trim();
  final section = category(title);
  final names =
      library.titles
          .where((t) => category(t) == section)
          .map((t) => (t['Collection'] as String? ?? '').trim())
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  const newValue = '\u0000new';
  const noneValue = '\u0000none';
  final picked = await showAdaptiveModal<String>(
    context,
    maxWidth: 420,
    builder: (sheetContext) {
      final lt = sheetContext.lt;
      Widget row(String value, String label, IconData icon, bool checked) =>
          ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: Icon(icon, color: checked ? lt.accent : lt.dim, size: 21),
            title: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: lt.ink, fontWeight: FontWeight.w600),
            ),
            trailing: checked
                ? Icon(Icons.check_rounded, color: lt.accent, size: 20)
                : null,
            onTap: () => Navigator.pop(sheetContext, value),
          );
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                tr('Подборка'),
                style: TextStyle(
                  color: lt.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  row(
                    noneValue,
                    tr('Без подборки'),
                    Icons.folder_off_outlined,
                    current.isEmpty,
                  ),
                  for (final name in names)
                    row(name, name, Icons.folder_outlined, name == current),
                  row(
                    newValue,
                    tr('Новая подборка…'),
                    Icons.create_new_folder_outlined,
                    false,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
  if (picked == null || !context.mounted) return;
  String? target;
  if (picked == noneValue) {
    target = null;
  } else if (picked == newValue) {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Новая подборка…')),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: tr('Название подборки')),
          onSubmitted: (v) => Navigator.pop(dialogContext, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(tr('Сохранить')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    target = name.trim();
  } else {
    target = picked;
  }
  if ((target ?? '') == current) return;
  LettHaptics.tap();
  library.moveTitleToCollection(titleId, target);
  showTopToast(
    context,
    target == null ? tr('Тайтл убран из подборки.') : trMovedToFolder(target),
  );
}

String trMovedToFolder(String name) => switch (LettL10n.lang) {
  'en' => 'Moved to “$name”.',
  'uk' => 'Перенесено в «$name».',
  _ => 'Перенесено в «$name».',
};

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
      setState(() => _error = tr('Введи название подборки.'));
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
        widget.assignMode
            ? tr('Назначить подборку')
            : tr('Переименовать подборку'),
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
                labelText: tr('Название подборки'),
                fillColor: lt.raised,
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _onlyCurrentCategory,
              onChanged: (value) =>
                  setState(() => _onlyCurrentCategory = value == true),
              title: Text(
                trOnlyInSection(widget.currentCategory),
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
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Отмена')),
        ),
        PressScale(
          child: FilledButton(
            onPressed: _submit,
            child: Text(tr('Сохранить')),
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

  /// Нормализованный прогресс прокрутки `0.0..1.0` для плавного появления подложки.
  final Widget Function(ValueListenable<double> scrolled) header;
  final Widget body;

  @override
  State<ScrolledHeaderColumn> createState() => _ScrolledHeaderColumnState();
}

class _ScrolledHeaderColumnState extends State<ScrolledHeaderColumn> {
  final _scrolled = ValueNotifier<double>(0);

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      final px = notification.metrics.pixels;
      final next = ((px - 12.0) / 48.0).clamp(0.0, 1.0);
      if ((next - _scrolled.value).abs() >= 0.01 ||
          next == 0 ||
          next == 1) {
        _scrolled.value = next;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (DesktopScope.isDesktop(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.header(_scrolled),
          Expanded(child: HeaderInset(top: 0, child: widget.body)),
        ],
      );
    }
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
    super.key,
  });

  final String title;
  final ValueListenable<double> scrolled;
  final List<Widget> actions;
  final bool back;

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
    return ValueListenableBuilder<double>(
      valueListenable: scrolled,
      builder: (context, progress, _) {
        final t = progress.clamp(0.0, 1.0);
        final animate = !MediaQuery.disableAnimationsOf(context);
        final blur = t > 0.02 && animate;
        final raisedColor = (lt.isLight ? lt.surface : lt.raised).withValues(
          alpha: blur ? 0.86 : 1,
        );
        final chipColor = Color.lerp(lt.ground, raisedColor, t) ?? lt.ground;

        Widget chip(Widget child, {EdgeInsets padding = EdgeInsets.zero}) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(pageHeaderPill / 2),
            child: BackdropFilter.grouped(
              enabled: blur,
              filter: ImageFilter.blur(sigmaX: 12 * t, sigmaY: 12 * t),
              child: AnimatedContainer(
                duration: animate
                    ? const Duration(milliseconds: 90)
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                height: pageHeaderPill,
                constraints: const BoxConstraints(minWidth: pageHeaderPill),
                padding: padding,
                color: chipColor,
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: 1,
                  child: child,
                ),
              ),
            ),
          );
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
                  padding: EdgeInsets.symmetric(horizontal: kTextInset + 12.0 * t),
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
          offset: Offset(0, -0.14 * t),
          duration: animate ? const Duration(milliseconds: 120) : Duration.zero,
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
    super.key,
  });

  final String title;
  final ValueListenable<double> scrolled;
  final List<Widget> actions;
  final bool back;

  @override
  Widget build(BuildContext context) {
    final desktop = DesktopScope.isDesktop(context);
    if (desktop) {
      final lt = context.lt;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 24, 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: lt.ink,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: 12),
              Row(mainAxisSize: MainAxisSize.min, children: actions),
            ],
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPageGutter, 8, kPageGutter, 0),
      child: LettPageHeader(
        title: title,
        scrolled: scrolled,
        actions: actions,
        back: back,
      ),
    );
  }
}
