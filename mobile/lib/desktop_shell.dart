import 'dart:async';
import 'dart:io' show Directory, File, Platform;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'poster_cache.dart';
import 'profile_section.dart';
import 'quick_search.dart';
import 'themes.dart';
import 'ui_parts.dart';
import 'updates.dart';

bool get isDesktopHost =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

class DesktopWindowChannel {
  const DesktopWindowChannel._();

  static Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await device.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Widget test hosts or non-Windows shells don't expose native window chrome.
    }
  }

  static Future<bool> isMaximized() async {
    try {
      return await device.invokeMethod<bool>('windowIsMaximized') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> minimize() => _invoke('windowMinimize');
  static Future<void> maximizeToggle() => _invoke('windowMaximizeToggle');
  static Future<void> closeToTray() => _invoke('windowClose');
  static Future<void> exitApp() => _invoke('windowExit');
  static Future<void> startDrag() => _invoke('windowStartDrag');
  static Future<void> setAlwaysOnTop(bool enabled) =>
      _invoke('windowSetAlwaysOnTop', enabled);
  static Future<void> trimMemory() => _invoke('trimMemory');

  static Future<String?> defaultStorage() async {
    try {
      return await device.invokeMethod<String>('defaultStorage');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<String?> pickFolder() async {
    try {
      return await device.invokeMethod<String>('pickFolder');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> openFolder([String? path]) =>
      _invoke('openFolder', path ?? '');

  static Future<bool> setStoragePath(String path) async {
    try {
      return await device.invokeMethod<bool>('setStoragePath', path) ?? false;
    } on MissingPluginException {
      return false;
    }
  }
}

class _DesktopNavObserver extends NavigatorObserver {
  _DesktopNavObserver(this.onChanged);

  final VoidCallback onChanged;

  void _notify() {
    WidgetsBinding.instance.addPostFrameCallback((_) => onChanged());
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _notify();
}

class _DesktopContentScope extends InheritedWidget {
  const _DesktopContentScope({
    required this.selectedTab,
    required this.buildToken,
    required this.library,
    required this.queueBuilder,
    required this.tasksBuilder,
    required this.statsBuilder,
    required this.onOpenBridge,
    required super.child,
  });

  final int selectedTab;
  final Object buildToken;
  final MobileLibrary library;
  final WidgetBuilder queueBuilder;
  final WidgetBuilder tasksBuilder;
  final WidgetBuilder statsBuilder;
  final VoidCallback onOpenBridge;

  static _DesktopContentScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DesktopContentScope>()!;

  @override
  bool updateShouldNotify(_DesktopContentScope oldWidget) =>
      selectedTab != oldWidget.selectedTab ||
      !identical(buildToken, oldWidget.buildToken);
}

class _DesktopRootTabView extends StatelessWidget {
  const _DesktopRootTabView();

  @override
  Widget build(BuildContext context) {
    final scope = _DesktopContentScope.of(context);
    return switch (scope.selectedTab) {
      1 => scope.tasksBuilder(context),
      2 => scope.statsBuilder(context),
      3 => _DesktopSettingsView(
        library: scope.library,
        onOpenBridge: scope.onOpenBridge,
      ),
      _ => scope.queueBuilder(context),
    };
  }
}

class DesktopShell extends StatefulWidget {
  const DesktopShell({
    required this.library,
    required this.selectedTab,
    required this.onSelectTab,
    required this.queueBuilder,
    required this.tasksBuilder,
    required this.statsBuilder,
    required this.onOpenBridge,
    this.bottomDockBuilder,
    this.onQuickAdd,
    this.onQuickSearch,
    this.nativeWindowControls = true,
    super.key,
  });

  final MobileLibrary library;
  final int selectedTab;
  final ValueChanged<int> onSelectTab;
  final WidgetBuilder queueBuilder;
  final WidgetBuilder tasksBuilder;
  final WidgetBuilder statsBuilder;
  final VoidCallback onOpenBridge;
  final Widget? Function(BuildContext context)? bottomDockBuilder;
  final ValueChanged<BuildContext>? onQuickAdd;
  final Future<void> Function(BuildContext navContext)? onQuickSearch;
  final bool nativeWindowControls;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

enum _DesktopOverlay { none, menu, profile }

class _DesktopShellState extends State<DesktopShell>
    with SingleTickerProviderStateMixin {
  late final ProfileAccountController _account = ProfileAccountController(
    library: widget.library,
  );
  late final AnimationController _railPulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final Animation<double> _railPulse = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: 0.955).chain(
        CurveTween(curve: Curves.easeOutCubic),
      ),
      weight: 40,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 0.955, end: 1.0).chain(
        CurveTween(curve: Curves.easeOutCubic),
      ),
      weight: 60,
    ),
  ]).animate(_railPulseController);

  final GlobalKey<NavigatorState> _contentNavKey = GlobalKey<NavigatorState>();
  late final _DesktopNavObserver _navObserver = _DesktopNavObserver(
    _syncNestedNavState,
  );
  final List<int> _backTabs = [];
  final List<int> _forwardTabs = [];
  bool _nestedCanPop = false;
  _DesktopOverlay _overlay = _DesktopOverlay.none;
  bool _maximized = false;
  bool _alwaysOnTop = false;
  final ValueNotifier<double> _scrollProgress = ValueNotifier<double>(0);

  bool get _canGoBack => _nestedCanPop || _backTabs.isNotEmpty;
  bool get _canGoForward => _forwardTabs.isNotEmpty;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    if (widget.nativeWindowControls) {
      device.setMethodCallHandler(_handleNativeEvent);
      unawaited(_syncWindowState());
    }
  }

  void _quickSearch() {
    final search = widget.onQuickSearch;
    if (search == null) return;
    _closeOverlay();
    final navCtx = _contentNavKey.currentState?.overlay?.context ?? context;
    unawaited(search(navCtx));
  }

  @override
  void didUpdateWidget(DesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedTab != widget.selectedTab &&
        _scrollProgress.value != 0) {
      _scrollProgress.value = 0;
    }
  }

  @override
  void dispose() {
    if (widget.nativeWindowControls) {
      device.setMethodCallHandler(null);
    }
    _scrollProgress.dispose();
    _railPulseController.dispose();
    _account.dispose();
    super.dispose();
  }

  void _syncNestedNavState() {
    if (!mounted) return;
    final canPop = _contentNavKey.currentState?.canPop() ?? false;
    if (canPop != _nestedCanPop) {
      _scrollProgress.value = 0;
      setState(() {
        _nestedCanPop = canPop;
      });
    }
  }

  Future<void> _syncWindowState() async {
    final zoomed = await DesktopWindowChannel.isMaximized();
    if (mounted && zoomed != _maximized) {
      setState(() => _maximized = zoomed);
    }
  }

  Future<dynamic> _handleNativeEvent(MethodCall call) async {
    if (call.method == 'windowMaximizedChanged' && call.arguments is bool) {
      if (mounted) {
        setState(() => _maximized = call.arguments as bool);
      }
    } else if (call.method == 'windowVisibilityChanged' &&
        call.arguments is bool) {
      final visible = call.arguments as bool;
      widget.library.active(visible);
      if (!visible) {
        // Keep decoded posters: wiping the image cache and trimming the
        // working set made the first scroll after restore stall.
        PosterCache.clearRam();
      }
    }
  }

  void _toggleOverlay(_DesktopOverlay target) {
    setState(() {
      _overlay = _overlay == target ? _DesktopOverlay.none : target;
    });
  }

  void _closeOverlay() {
    if (_overlay != _DesktopOverlay.none) {
      setState(() => _overlay = _DesktopOverlay.none);
    }
  }

  void _pulseRail() {
    if (!MediaQuery.disableAnimationsOf(context)) {
      _railPulseController.forward(from: 0);
    }
  }

  void _navigateTab(int nextTab, {bool recordHistory = true}) {
    _closeOverlay();
    _contentNavKey.currentState?.popUntil((route) => route.isFirst);
    if (nextTab == widget.selectedTab) {
      if (_scrollProgress.value != 0) {
        _scrollProgress.value = 0;
      }
      return;
    }
    if (recordHistory) {
      _backTabs.add(widget.selectedTab);
      _forwardTabs.clear();
    }
    _pulseRail();
    widget.onSelectTab(nextTab);
  }

  void _goBack() {
    _closeOverlay();
    final nav = _contentNavKey.currentState;
    if (_nestedCanPop && nav != null && nav.canPop()) {
      nav.pop();
      return;
    }
    if (_backTabs.isEmpty) return;
    final prev = _backTabs.removeLast();
    _forwardTabs.add(widget.selectedTab);
    _navigateTab(prev, recordHistory: false);
  }

  void _goForward() {
    _closeOverlay();
    if (_forwardTabs.isEmpty) return;
    final next = _forwardTabs.removeLast();
    _backTabs.add(widget.selectedTab);
    _navigateTab(next, recordHistory: false);
  }

  bool _onContentScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      final next = (notification.metrics.pixels / 28.0).clamp(0.0, 1.0);
      if ((next - _scrollProgress.value).abs() >= 0.02 ||
          next == 0 ||
          next == 1) {
        _scrollProgress.value = next;
      }
    }
    return false;
  }

  Future<void> _toggleAlwaysOnTop() async {
    final next = !_alwaysOnTop;
    setState(() => _alwaysOnTop = next);
    await DesktopWindowChannel.setAlwaysOnTop(next);
  }

  void _openSubpage(WidgetBuilder builder) {
    _closeOverlay();
    _contentNavKey.currentState?.push<void>(
      MaterialPageRoute<void>(builder: builder),
    );
  }

  void _showAboutDialog() {
    final lt = context.lt;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      builder: (dialogContext) => Dialog(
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('О LettList'),
                    style: TextStyle(
                      color: lt.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'LettList $kAppVersion',
                    style: TextStyle(
                      color: lt.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr('Единый клиент Windows и Android на Flutter.'),
                    style: TextStyle(color: lt.dim, fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  PressScale(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        _openSubpage((_) => const UpdatesPage());
                      },
                      icon: const Icon(Icons.system_update_rounded, size: 17),
                      label: Text(tr('Проверить обновления')),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerRight,
                    child: PressScale(
                      child: FilledButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: Text(tr('Закрыть')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final error = widget.library.storageError;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final compactRail = screenWidth < 760;
    final tabs = [
      (Icons.ondemand_video_rounded, tr('Очередь')),
      (Icons.checklist_rounded, tr('Дела')),
      (Icons.bar_chart_rounded, tr('Статистика')),
    ];

    return DesktopScope(
      enabled: true,
      onOpenSignIn: () {
        _closeOverlay();
        final navCtx = _contentNavKey.currentState?.overlay?.context ?? context;
        unawaited(_account.openSignIn(navCtx));
      },
      onOpenSettings: () => _navigateTab(3),
      child: Builder(
        builder: (shellCtx) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_overlay != _DesktopOverlay.none) {
                _closeOverlay();
              } else if (_nestedCanPop) {
                _goBack();
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
                _goBack,
            const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
                _goForward,
            const SingleActivator(LogicalKeyboardKey.digit1, control: true):
                () => _navigateTab(0),
            const SingleActivator(LogicalKeyboardKey.digit2, control: true):
                () => _navigateTab(1),
            const SingleActivator(LogicalKeyboardKey.digit3, control: true):
                () => _navigateTab(2),
            const SingleActivator(LogicalKeyboardKey.comma, control: true):
                () => _navigateTab(3),
            const SingleActivator(LogicalKeyboardKey.keyN, control: true): () {
              _closeOverlay();
              final navCtx =
                  _contentNavKey.currentState?.overlay?.context ?? shellCtx;
              widget.onQuickAdd?.call(navCtx);
            },
            const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                _quickSearch,
            const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                _quickSearch,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: lt.ground,
              body: DecoratedBox(
                decoration: BoxDecoration(
                  color: lt.ground,
                  border: _maximized ? null : Border.all(color: lt.edge),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Column(
                      children: [
                        _buildTitleBar(shellCtx, lt),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                            child: Text(
                              error,
                              style: TextStyle(color: lt.error),
                            ),
                          ),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildRail(lt, compactRail, tabs),
                              Expanded(
                                child: ClipRect(
                                  child: NotificationListener<ScrollNotification>(
                                    onNotification: _onContentScroll,
                                    child: _DesktopContentScope(
                                      selectedTab: widget.selectedTab,
                                      buildToken: Object(),
                                      library: widget.library,
                                      queueBuilder: widget.queueBuilder,
                                      tasksBuilder: widget.tasksBuilder,
                                      statsBuilder: widget.statsBuilder,
                                      onOpenBridge: widget.onOpenBridge,
                                      child: Align(
                                        alignment: Alignment.topCenter,
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 1920,
                                          ),
                                          child: Navigator(
                                            key: _contentNavKey,
                                            observers: [_navObserver],
                                            onGenerateRoute: (_) =>
                                                PageRouteBuilder<void>(
                                                  transitionDuration:
                                                      Duration.zero,
                                                  reverseTransitionDuration:
                                                      Duration.zero,
                                                  pageBuilder: (_, _, _) =>
                                                      const _DesktopRootTabView(),
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (widget.bottomDockBuilder != null &&
                        !_nestedCanPop &&
                        widget.selectedTab == 0)
                      Builder(
                        builder: (dockCtx) {
                          final navCtx =
                              _contentNavKey.currentState?.overlay?.context ??
                              dockCtx;
                          final dock = widget.bottomDockBuilder!(navCtx);
                          if (dock == null) return const SizedBox.shrink();
                          return Positioned(
                            left: 16,
                            right: 16,
                            bottom: 14,
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 520),
                                child: dock,
                              ),
                            ),
                          );
                        },
                      ),
                    Positioned(
                      top: 52,
                      right: 16,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: UpdateBanner(
                          onOpen: () =>
                              _openSubpage((_) => const UpdatesPage()),
                        ),
                      ),
                    ),
                    if (_overlay != _DesktopOverlay.none) ...[
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 44,
                        bottom: 0,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: _closeOverlay,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      if (_overlay == _DesktopOverlay.menu)
                        Positioned(
                          left: 12,
                          top: 48,
                          child: _buildWindowMenu(shellCtx, lt),
                        ),
                      if (_overlay == _DesktopOverlay.profile)
                        Positioned(
                          right: 12,
                          top: 48,
                          child: _buildProfilePopover(lt),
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
  }

  Widget _buildTitleBar(BuildContext context, LettTheme lt) {
    return SizedBox(
      height: 44,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: lt.ground),
          Align(
            alignment: Alignment.bottomCenter,
            child: ValueListenableBuilder<double>(
              valueListenable: _scrollProgress,
              builder: (context, progress, _) {
                final alpha = (0.4 * progress).clamp(0.0, 0.4);
                if (alpha <= 0) return const SizedBox.shrink();
                return Container(
                  height: 1,
                  color: lt.edge.withValues(alpha: alpha),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 6),
            child: Row(
              children: [
                _CaptionIconButton(
                  tooltip: tr('Меню'),
                  icon: Icons.menu_rounded,
                  iconSize: 19,
                  onPressed: () => _toggleOverlay(_DesktopOverlay.menu),
                ),
                const SizedBox(width: 2),
                _CaptionIconButton(
                  tooltip: tr('Назад'),
                  icon: Icons.arrow_back_rounded,
                  iconSize: 18,
                  width: 32,
                  onPressed: _canGoBack ? _goBack : null,
                ),
                _CaptionIconButton(
                  tooltip: tr('Вперёд'),
                  icon: Icons.arrow_forward_rounded,
                  iconSize: 18,
                  width: 32,
                  onPressed: _canGoForward ? _goForward : null,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onPanStart: widget.nativeWindowControls
                        ? (_) => unawaited(DesktopWindowChannel.startDrag())
                        : null,
                    onDoubleTap: widget.nativeWindowControls
                        ? () => unawaited(DesktopWindowChannel.maximizeToggle())
                        : null,
                    child: SizedBox(
                      height: 44,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'LettList',
                          style: TextStyle(
                            color: lt.ink.withValues(alpha: 0.88),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.onQuickSearch != null) ...[
                  _QuickSearchPill(onPressed: _quickSearch),
                  const SizedBox(width: 8),
                ],
                _buildLettIdPill(lt),
                const SizedBox(width: 10),
                _CaptionIconButton(
                  tooltip: tr('Свернуть'),
                  icon: Icons.remove_rounded,
                  iconSize: 18,
                  onPressed: () => unawaited(DesktopWindowChannel.minimize()),
                ),
                _CaptionIconButton(
                  tooltip: _maximized ? tr('Восстановить') : tr('Развернуть'),
                  icon: _maximized
                      ? Icons.filter_none_rounded
                      : Icons.crop_square_rounded,
                  iconSize: 15,
                  onPressed: () =>
                      unawaited(DesktopWindowChannel.maximizeToggle()),
                ),
                _CaptionIconButton(
                  tooltip: tr('Закрыть'),
                  icon: Icons.close_rounded,
                  iconSize: 17,
                  destructiveHover: true,
                  onPressed: () =>
                      unawaited(DesktopWindowChannel.closeToTray()),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLettIdPill(LettTheme lt) {
    final library = widget.library;
    final avatarBytes = library.profileAvatarBytes;
    final connected = library.hubConnected;
    final name = library.profileName;
    final handle = library.profileHandle;
    final display = name.isNotEmpty
        ? name
        : (handle.isNotEmpty ? handle : 'LL');

    Widget avatar;
    if (connected && avatarBytes != null) {
      avatar = ClipOval(
        child: SizedBox.square(
          dimension: 22,
          child: Image.memory(
            avatarBytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _miniFallback(lt, connected, display),
          ),
        ),
      );
    } else {
      avatar = _miniFallback(lt, connected, display);
    }

    return PressScale(
      downScale: 0.96,
      child: Material(
        key: const Key('desktop-lettid-pill'),
        color: lt.surface,
        shape: StadiumBorder(side: BorderSide(color: lt.edge)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _toggleOverlay(_DesktopOverlay.profile),
          customBorder: const StadiumBorder(),
          hoverColor: lt.hover,
          child: SizedBox(
            height: 32,
            child: Padding(
              padding: const EdgeInsets.only(left: 6, right: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  avatar,
                  const SizedBox(width: 8),
                  Text(
                    'LettID',
                    style: TextStyle(
                      color: lt.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _miniFallback(LettTheme lt, bool connected, String display) {
    if (!connected) {
      return Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: lt.raised, shape: BoxShape.circle),
        child: Icon(Icons.person_outline_rounded, size: 14, color: lt.dim),
      );
    }
    return Container(
      width: 22,
      height: 22,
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
        profileInitials(display),
        style: TextStyle(
          color: lt.darkInk,
          fontSize: 9,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildRail(
    LettTheme lt,
    bool compactRail,
    List<(IconData, String)> tabs,
  ) {
    final railWidth = compactRail ? 58.0 : 76.0;
    final itemWidth = compactRail ? 39.0 : 54.0;
    final itemHeight = compactRail ? 39.0 : 48.0;
    final activeIndex =
        widget.selectedTab >= 0 && widget.selectedTab < tabs.length
        ? widget.selectedTab
        : -1;
    final animate = !MediaQuery.disableAnimationsOf(context);
    final slideDuration = animate ? const Duration(milliseconds: 210) : Duration.zero;
    final fadeDuration = animate ? const Duration(milliseconds: 155) : Duration.zero;

    return SizedBox(
      width: railWidth,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 12, 2, 12),
        child: Align(
          alignment: widget.library.railCentered
              ? Alignment.center
              : Alignment.topCenter,
          child: ScaleTransition(
            scale: _railPulse,
            child: PressScale(
              downScale: 0.965,
              enabled: animate,
              child: DecoratedBox(
                key: const Key('desktop-rail-panel'),
                decoration: BoxDecoration(
                  color: lt.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: lt.edge),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Stack(
                    children: [
                      AnimatedPositioned(
                        duration: slideDuration,
                        curve: Curves.easeOutCubic,
                        left: 0,
                        right: 0,
                        top: (activeIndex >= 0 ? activeIndex : 0) * (itemHeight + 2) + 1,
                        height: itemHeight,
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: activeIndex >= 0 ? 1.0 : 0.0,
                            duration: fadeDuration,
                            curve: Curves.easeOutCubic,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: lt.accent,
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < tabs.length; i++)
                            _railItem(
                              index: i,
                              icon: tabs[i].$1,
                              label: tabs[i].$2,
                              compact: compactRail,
                              width: itemWidth,
                              height: itemHeight,
                              animate: animate,
                              lt: lt,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _railItem({
    required int index,
    required IconData icon,
    required String label,
    required bool compact,
    required double width,
    required double height,
    required bool animate,
    required LettTheme lt,
  }) {
    final selected = widget.selectedTab == index;
    return _RailTabButton(
      icon: icon,
      label: label,
      compact: compact,
      width: width,
      height: height,
      selected: selected,
      animate: animate,
      lt: lt,
      onTap: () => _navigateTab(index),
    );
  }

  Widget _buildWindowMenu(BuildContext menuContext, LettTheme lt) {
    Widget item(
      String label,
      IconData icon,
      VoidCallback onTap, {
      Color? color,
      bool checked = false,
    }) {
      return PressScale(
        downScale: 0.98,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              _closeOverlay();
              onTap();
            },
            borderRadius: BorderRadius.circular(10),
            hoverColor: color != null
                ? color.withValues(alpha: 0.14)
                : lt.hover,
            child: SizedBox(
              height: 34,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Icon(icon, size: 17, color: color ?? lt.dim),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: color ?? lt.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (checked)
                      Icon(Icons.check_rounded, size: 16, color: lt.accent),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget divider() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Divider(height: 1, color: lt.edge),
    );

    return FrostedSurface(
      key: const Key('desktop-window-menu'),
      radius: FrostedSurface.menuRadius,
      shadows: FrostedSurface.menuShadows(lt),
      child: SizedBox(
        width: 224,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              item(tr('Настройки'), Icons.tune_rounded, () => _navigateTab(3)),
              divider(),
              item(
                tr('Свернуть'),
                Icons.remove_rounded,
                () => unawaited(DesktopWindowChannel.minimize()),
              ),
              item(
                _maximized ? tr('Восстановить') : tr('Развернуть'),
                _maximized
                    ? Icons.filter_none_rounded
                    : Icons.crop_square_rounded,
                () => unawaited(DesktopWindowChannel.maximizeToggle()),
              ),
              item(
                tr('Поверх окон'),
                Icons.push_pin_outlined,
                () => unawaited(_toggleAlwaysOnTop()),
                checked: _alwaysOnTop,
              ),
              item(
                tr('Скрыть в трей'),
                Icons.visibility_off_outlined,
                () => unawaited(DesktopWindowChannel.closeToTray()),
              ),
              divider(),
              item(
                tr('О приложении'),
                Icons.info_outline_rounded,
                _showAboutDialog,
              ),
              item(
                tr('Выход'),
                Icons.power_settings_new_rounded,
                () => unawaited(DesktopWindowChannel.exitApp()),
                color: lt.error,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfilePopover(LettTheme lt) {
    final library = widget.library;
    final user = library.hubUser;

    return ListenableBuilder(
      listenable: Listenable.merge([library, _account]),
      builder: (context, _) {
        final name = library.profileName;
        final handle = library.profileHandle;
        final display = name.isNotEmpty
            ? name
            : (handle.isNotEmpty ? '@$handle' : tr('Профиль LettID'));
        final avatarBytes = library.profileAvatarBytes;
        final devices = library.hubDevices;
        final otherCount =
            devices
                ?.where((d) => !d.current && d.id != library.profileDeviceId)
                .length ??
            0;
        final deviceCount = devices != null ? otherCount + 1 : 1;

        Widget fallbackAvatar() => Container(
          width: 60,
          height: 60,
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
            profileInitials(display),
            style: TextStyle(
              color: lt.darkInk,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        );

        final avatar = ClipOval(
          child: SizedBox.square(
            dimension: 60,
            child: avatarBytes != null
                ? Image.memory(
                    avatarBytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => fallbackAvatar(),
                  )
                : fallbackAvatar(),
          ),
        );

        Widget popoverRow({
          required IconData icon,
          required String label,
          required Widget trailing,
          required VoidCallback onTap,
          Color? inkColor,
        }) {
          return PressScale(
            downScale: 0.99,
            child: InkWell(
              onTap: () {
                _closeOverlay();
                onTap();
              },
              hoverColor: inkColor != null
                  ? inkColor.withValues(alpha: 0.12)
                  : lt.hover,
              child: SizedBox(
                height: 54,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Icon(icon, size: 22, color: inkColor ?? lt.dim),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(
                            color: inkColor ?? lt.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      trailing,
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        Widget insetDivider() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Divider(
            height: 1,
            color: lt.edge.withValues(alpha: 0.45),
          ),
        );

        return FrostedSurface(
          key: const Key('desktop-lettid-popover'),
          radius: FrostedSurface.menuRadius,
          shadows: FrostedSurface.menuShadows(lt),
          child: SizedBox(
            width: 360,
            child: !library.hubConnected || user == null
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('Аккаунт LettID'),
                            style: TextStyle(
                              color: lt.ink,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        PressScale(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              shape: const StadiumBorder(),
                            ),
                            onPressed: () {
                              _closeOverlay();
                              unawaited(_account.openSignIn(context));
                            },
                            child: Text(tr('Войти через LettID')),
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 16, 14, 14),
                        child: Row(
                          children: [
                            PressScale(
                              downScale: 0.95,
                              child: InkWell(
                                onTap: () {
                                  _closeOverlay();
                                  unawaited(_account.changeAvatar(context));
                                },
                                customBorder: const CircleBorder(),
                                child: avatar,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    display,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: lt.ink,
                                      fontSize: 19,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (handle.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      '@$handle',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: lt.dim,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            PressScale(
                              child: IconButton(
                                tooltip: tr('Изменить'),
                                icon: Icon(
                                  Icons.edit_outlined,
                                  color: lt.ink,
                                  size: 20,
                                ),
                                onPressed: () {
                                  _closeOverlay();
                                  unawaited(_account.openEditSheet(context));
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      popoverRow(
                        icon: Icons.wifi_tethering_rounded,
                        label: tr('Подключение'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LettStatusPill(
                              online: library.online,
                              syncing: _account.syncing || library.busy,
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: lt.dim,
                              size: 20,
                            ),
                          ],
                        ),
                        onTap: () =>
                            unawaited(_account.openConnection(context)),
                      ),
                      insetDivider(),
                      popoverRow(
                        icon: Icons.devices_rounded,
                        label: tr('Устройства'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$deviceCount',
                              style: TextStyle(color: lt.dim, fontSize: 13.5),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: lt.dim,
                              size: 20,
                            ),
                          ],
                        ),
                        onTap: () => unawaited(_account.manageDevices(context)),
                      ),
                      insetDivider(),
                      popoverRow(
                        icon: Icons.open_in_new_rounded,
                        label: tr('Управлять аккаунтом'),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: lt.dim,
                          size: 20,
                        ),
                        onTap: () =>
                            unawaited(_account.openLettHubWeb(context)),
                      ),
                      insetDivider(),
                      popoverRow(
                        icon: Icons.logout_rounded,
                        label: tr('Выйти'),
                        inkColor: lt.error,
                        trailing: const SizedBox.shrink(),
                        onTap: () => unawaited(_account.logout(context)),
                      ),
                      const SizedBox(height: 6),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _CaptionIconButton extends StatelessWidget {
  const _CaptionIconButton({
    required this.tooltip,
    required this.icon,
    required this.iconSize,
    required this.onPressed,
    this.width = 36,
    this.destructiveHover = false,
  });

  final String tooltip;
  final IconData icon;
  final double iconSize;
  final VoidCallback? onPressed;
  final double width;
  final bool destructiveHover;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final enabled = onPressed != null;
    final button = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        hoverColor: destructiveHover
            ? lt.error.withValues(alpha: 0.20)
            : lt.hover,
        child: SizedBox(
          width: width,
          height: 32,
          child: Icon(
            icon,
            size: iconSize,
            color: enabled ? lt.ink : lt.quiet,
          ),
        ),
      ),
    );
    return Tooltip(
      message: tooltip,
      child: enabled ? PressScale(downScale: 0.92, child: button) : button,
    );
  }
}

class _RailTabButton extends StatefulWidget {
  const _RailTabButton({
    required this.icon,
    required this.label,
    required this.compact,
    required this.width,
    required this.height,
    required this.selected,
    required this.animate,
    required this.lt,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool compact;
  final double width;
  final double height;
  final bool selected;
  final bool animate;
  final LettTheme lt;
  final VoidCallback onTap;

  @override
  State<_RailTabButton> createState() => _RailTabButtonState();
}

class _RailTabButtonState extends State<_RailTabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final lt = widget.lt;
    final selected = widget.selected;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Tooltip(
        message: widget.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: widget.animate
                  ? const Duration(milliseconds: 120)
                  : Duration.zero,
              curve: Curves.easeOutCubic,
              width: widget.width,
              height: widget.height,
              decoration: BoxDecoration(
                color: !selected && _hovered
                    ? lt.hover.withValues(alpha: 0.55)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: selected ? 1.0 : 0.0),
                duration: widget.animate
                    ? const Duration(milliseconds: 160)
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                builder: (context, t, _) {
                  final fg = Color.lerp(lt.dim, lt.darkInk, t) ?? lt.dim;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        widget.icon,
                        size: widget.compact ? 20 : 21,
                        color: fg,
                      ),
                      if (!widget.compact) ...[
                        const SizedBox(height: 2),
                        Text(
                          widget.label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.fade,
                          style: TextStyle(
                            color: fg,
                            fontSize: 9.5,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopSettingsView extends StatefulWidget {
  const _DesktopSettingsView({
    required this.library,
    required this.onOpenBridge,
  });

  final MobileLibrary library;
  final VoidCallback onOpenBridge;

  @override
  State<_DesktopSettingsView> createState() => _DesktopSettingsViewState();
}

class _DesktopSettingsViewState extends State<_DesktopSettingsView> {
  bool _showAllThemes = false;
  bool _movingStorage = false;
  String? _defaultStoragePath;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDefaultStorage());
  }

  Future<void> _loadDefaultStorage() async {
    final path = await DesktopWindowChannel.defaultStorage();
    if (mounted && path != null && path.isNotEmpty) {
      setState(() => _defaultStoragePath = path);
    }
  }

  Future<void> _changeStorageFolder() async {
    if (_movingStorage) return;
    final picked = await DesktopWindowChannel.pickFolder();
    if (picked == null || !mounted) return;
    final current = widget.library.storageDirectory.path.toLowerCase();
    if (picked.toLowerCase() == current) return;
    await _applyStorageSwitch(Directory(picked), resetToDefault: false);
  }

  Future<void> _resetStorageFolder() async {
    final def = _defaultStoragePath;
    if (_movingStorage || def == null || def.isEmpty) return;
    final current = widget.library.storageDirectory.path.toLowerCase();
    if (def.toLowerCase() == current) return;
    await _applyStorageSwitch(Directory(def), resetToDefault: true);
  }

  Future<void> _applyStorageSwitch(
    Directory targetDir, {
    required bool resetToDefault,
  }) async {
    final targetLibrary = File('${targetDir.path}/library.json');
    var migrateCurrent = true;
    if (await targetLibrary.exists() && mounted) {
      final lt = context.lt;
      final choice = await showDialog<String>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.34),
        builder: (dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: FrostedSurface(
            radius: 20,
            shadows: FrostedSurface.menuShadows(lt),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('В папке уже есть данные'),
                      style: TextStyle(
                        color: lt.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      trFolderSwitchPrompt(targetDir.path),
                      style: TextStyle(color: lt.dim, fontSize: 13.5),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext, 'cancel'),
                          child: Text(tr('Отмена')),
                        ),
                        OutlinedButton(
                          onPressed: () => Navigator.pop(dialogContext, 'open'),
                          child: Text(tr('Открыть из папки')),
                        ),
                        PressScale(
                          child: FilledButton(
                            onPressed: () =>
                                Navigator.pop(dialogContext, 'migrate'),
                            child: Text(tr('Перенести текущие')),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      if (choice == null || choice == 'cancel' || !mounted) return;
      migrateCurrent = choice == 'migrate';
    }

    setState(() => _movingStorage = true);
    try {
      await widget.library.switchStorageDirectory(
        targetDir,
        migrateCurrent: migrateCurrent,
        resetToDefault: resetToDefault,
      );
      if (mounted) {
        showTopToast(
          context,
          migrateCurrent
              ? tr('Папка данных изменена и библиотека перенесена.')
              : tr('Открыта библиотека из выбранной папки.'),
        );
      }
    } catch (_) {
      if (mounted) {
        showTopToast(
          context,
          tr('Не удалось переключить папку данных.'),
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _movingStorage = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final library = widget.library;
    final activeId = themeById(library.themeId).id;
    final shownThemes = _showAllThemes
        ? lettThemes
        : lettThemes.take(4).toList();
    final currentPath = library.storageDirectory.path;
    final isDefaultPath =
        _defaultStoragePath == null ||
        _defaultStoragePath!.toLowerCase() == currentPath.toLowerCase();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 24, 28),
      children: [
            Text(
              tr('Настройки'),
              style: TextStyle(
                color: lt.ink,
                fontSize: 28,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 18),
            LettSectionLabel(tr('Тема')),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: shownThemes.length,
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 260,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 2.1,
              ),
              itemBuilder: (context, index) {
                final preset = shownThemes[index];
                final selected = preset.id == activeId;
                return PressScale(
                  child: Material(
                    color: lt.surface,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => library.setTheme(preset.id),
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
                                  horizontal: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: preset.ground,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'LettList',
                                        style: TextStyle(
                                          color: preset.ink,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      width: 12,
                                      height: 12,
                                      decoration: BoxDecoration(
                                        color: preset.accent,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              tr(preset.name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: selected ? lt.accent : lt.ink,
                                fontSize: 12.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: PressScale(
                child: OutlinedButton.icon(
                  onPressed: () =>
                      setState(() => _showAllThemes = !_showAllThemes),
                  icon: Icon(
                    _showAllThemes
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                  ),
                  label: Text(_showAllThemes ? tr('Свернуть') : tr('Все темы')),
                ),
              ),
            ),
            const SizedBox(height: 24),
            LayoutBuilder(
              builder: (context, constraints) {
                final railAndAppColumn = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LettSectionLabel(tr('Левое меню')),
                    Row(
                      children: [
                        Expanded(
                          child: _RailChoiceTile(
                            label: tr('Сверху'),
                            selected: !library.railCentered,
                            onTap: () => library.setRailCentered(false),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _RailChoiceTile(
                            label: tr('По центру'),
                            selected: library.railCentered,
                            onTap: () => library.setRailCentered(true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    LettSectionLabel(tr('Язык')),
                    Row(
                      children: [
                        Expanded(
                          child: _RailChoiceTile(
                            label: 'Русский',
                            selected: library.language == 'ru',
                            onTap: () => library.setLanguage('ru'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _RailChoiceTile(
                            label: 'Українська',
                            selected: library.language == 'uk',
                            onTap: () => library.setLanguage('uk'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _RailChoiceTile(
                            label: 'English',
                            selected: library.language == 'en',
                            onTap: () => library.setLanguage('en'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _RailChoiceTile(
                            label: tr('Системный'),
                            selected: library.language == 'system',
                            onTap: () => library.setLanguage('system'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    LettSectionLabel(tr('Приложение')),
                    PressScale(
                      downScale: 0.99,
                      child: Material(
                        color: lt.surface,
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: Icon(
                            Icons.system_update_rounded,
                            color: lt.dim,
                          ),
                          title: Text(tr('Обновления')),
                          subtitle: ListenableBuilder(
                            listenable: updater,
                            builder: (_, _) =>
                                Text(updatesMenuSubtitle(updater)),
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: lt.dim,
                          ),
                          onTap: () => Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => const UpdatesPage(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
                final storageColumn = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LettSectionLabel(tr('Папка данных')),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: lt.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: lt.edge),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              currentPath,
                              style: TextStyle(color: lt.dim, fontSize: 13),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                PressScale(
                                  child: OutlinedButton.icon(
                                    onPressed: () => unawaited(
                                      DesktopWindowChannel.openFolder(
                                        currentPath,
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.folder_open_rounded,
                                      size: 17,
                                    ),
                                    label: Text(tr('Открыть')),
                                  ),
                                ),
                                PressScale(
                                  child: FilledButton.tonalIcon(
                                    onPressed: _movingStorage
                                        ? null
                                        : () => unawaited(
                                            _changeStorageFolder(),
                                          ),
                                    icon: const Icon(
                                      Icons.drive_file_move_outlined,
                                      size: 17,
                                    ),
                                    label: Text(
                                      _movingStorage
                                          ? tr('Перенос…')
                                          : tr('Изменить…'),
                                    ),
                                  ),
                                ),
                                if (!isDefaultPath)
                                  PressScale(
                                    child: TextButton(
                                      onPressed: _movingStorage
                                          ? null
                                          : () => unawaited(
                                              _resetStorageFolder(),
                                            ),
                                      child: Text(tr('Сбросить')),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
                if (constraints.maxWidth >= 820) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: railAndAppColumn),
                      const SizedBox(width: 16),
                      Expanded(child: storageColumn),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    railAndAppColumn,
                    const SizedBox(height: 24),
                    storageColumn,
                  ],
                );
              },
            ),
            const AppVersionFooter(),
          ],
    );
  }
}

class _RailChoiceTile extends StatelessWidget {
  const _RailChoiceTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return PressScale(
      child: Material(
        color: selected ? lt.accent : lt.surface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: selected ? lt.accent : lt.edge),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? lt.darkInk : lt.ink,
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickSearchPill extends StatelessWidget {
  const _QuickSearchPill({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return Tooltip(
      message: '${trQuickSearch()} (Ctrl+K)',
      child: Material(
        color: lt.surface,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: onPressed,
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: lt.edge),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.search_rounded, size: 15, color: lt.dim),
                const SizedBox(width: 6),
                Text(
                  tr('Найти'),
                  style: TextStyle(color: lt.dim, fontSize: 12.5),
                ),
                const SizedBox(width: 10),
                Text(
                  'Ctrl K',
                  style: TextStyle(
                    color: lt.quiet,
                    fontSize: 11,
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
}
