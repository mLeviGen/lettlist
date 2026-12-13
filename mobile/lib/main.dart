import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge_qr.dart';
import 'catalog.dart' show CatalogPage;
import 'letthub_sheet.dart';
import 'library.dart';
import 'poster_cache.dart';
import 'themes.dart';
import 'ui_parts.dart';
import 'haptics.dart';

// Kept exported for catalog.dart compatibility; main.dart uses context.lt.* everywhere.
const dim = Color(0xffacabb5);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final path = await device.invokeMethod<String>('storage');
    if (path == null) throw StateError('Нет папки данных.');
    PosterCache.configure(Directory('$path/posters'));
    final library = MobileLibrary(File('$path/library.json'));
    await library.load();
    runApp(LettListApp(library: library));
  } catch (_) {
    runApp(
      MaterialApp(
        theme: buildLettThemeData(themeById(null)),
        home: const Scaffold(
          body: SafeArea(
            child: Center(child: Text('Не удалось открыть список LettList.')),
          ),
        ),
      ),
    );
  }
}

class LettListApp extends StatelessWidget {
  const LettListApp({required this.library, super.key});
  final MobileLibrary library;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final lt = themeById(library.themeId);
      final overlay = SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        statusBarIconBrightness: lt.isLight
            ? Brightness.dark
            : Brightness.light,
        statusBarBrightness: lt.isLight ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness: lt.isLight
            ? Brightness.dark
            : Brightness.light,
      );
      SystemChrome.setSystemUIOverlayStyle(overlay);
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlay,
        child: MaterialApp(
          title: 'LettList',
          debugShowCheckedModeBanner: false,
          theme: buildLettThemeData(lt),
          locale: const Locale('ru'),
          supportedLocales: const [Locale('ru'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: LibraryScreen(library: library),
          onGenerateRoute: (settings) {
            final offer = BridgeQrOffer.parse(settings.name ?? '');
            if (offer == null ||
                !isLocalBridgeAddress(offer.server.toString())) {
              return null;
            }
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => BridgePage(library: library, qrOffer: offer),
            );
          },
        ),
      );
    },
  );
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({required this.library, super.key});
  final MobileLibrary library;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with WidgetsBindingObserver {
  int tab = 0;
  String section = 'Тайтлы';
  String? collection;
  String filter = 'all';
  String query = '';
  bool showCollections = false;
  final Set<String> expandedCollections = {};
  String? expandedContinueTitleId;
  int _shownHubExpiry = 0;
  late final TextEditingController _searchController = TextEditingController();
  MobileLibrary get library => widget.library;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    library.addListener(_onHubSessionChanged);
    library.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      library.active(state == AppLifecycleState.resumed);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    library.removeListener(_onHubSessionChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _openBridge() {
    unawaited(openLettHubPage(context, library));
  }

  void _onHubSessionChanged() {
    if (_shownHubExpiry == library.hubSessionExpiry) return;
    _shownHubExpiry = library.hubSessionExpiry;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !library.hubConnected &&
          ModalRoute.of(context)?.isCurrent == true) {
        _openBridge();
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final lt = context.lt;
      final error = library.storageError;
      return Scaffold(
        body: SafeArea(
          top: false,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Column(
                children: [
                  if (error != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        17,
                        6 + MediaQuery.paddingOf(context).top,
                        17,
                        6,
                      ),
                      child: Text(error, style: TextStyle(color: lt.error)),
                    ),
                  Expanded(
                    child: Builder(
                      builder: (innerContext) => MediaQuery.removePadding(
                        context: innerContext,
                        removeTop: error != null,
                        child: Builder(
                          builder: (tabContext) => switch (tab) {
                            1 => _tasks(tabContext),
                            2 => _stats(tabContext),
                            3 => MoreMenu(
                              library: library,
                              onOpenBridge: _openBridge,
                            ),
                            _ => _queue(tabContext),
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (tab == 3 || error != null) const StatusBarFade(),
            ],
          ),
        ),
        bottomNavigationBar: LettListTabs(
          selectedIndex: tab,
          onSelected: valueHaptic(
            (value) => setState(() => tab = value),
            hapticLight,
          ),
        ),
      );
    },
  );

  static int _statusOrder(String status) => switch (status) {
    'watching' => 0,
    'planned' => 1,
    _ => 2,
  };

  Widget _queue(BuildContext context) {
    final lt = context.lt;
    final titles = library.titles;
    final videos = titles
        .where((title) => category(title) == 'Тайтлы')
        .toList();
    bool hasStatus(Fields title, String value) =>
        library.status(title['Id'] as String) == value;

    final lastOpened = <String, int>{};
    for (final event in library.history) {
      final id = event['TitleId'] as String?;
      final at = event['At'] as int? ?? 0;
      if (id != null && at > (lastOpened[id] ?? 0)) {
        lastOpened[id] = at;
      }
    }

    final watching =
        videos.where((title) => hasStatus(title, 'watching')).toList()..sort(
          (a, b) =>
              (lastOpened[b['Id']] ?? 0).compareTo(lastOpened[a['Id']] ?? 0),
        );
    final planned = videos.where((title) => hasStatus(title, 'planned')).length;

    final inSection = titles
        .where((title) => category(title) == section)
        .toList();
    final collections =
        inSection
            .map((title) => (title['Collection'] as String? ?? '').trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final selectedGroup = collections.contains(collection) ? collection : null;
    final term = query.trim().toLowerCase();

    final shown =
        inSection.where((title) {
          final col = (title['Collection'] as String? ?? '').trim();
          final matchesGroup =
              showCollections || selectedGroup == null || col == selectedGroup;
          final matchesStatus = filter == 'all' || hasStatus(title, filter);
          final haystack =
              '${title['Name'] ?? ''} ${title['SourceUrl'] ?? ''} ${showCollections ? col : ''}'
                  .toLowerCase();
          return matchesGroup && matchesStatus && haystack.contains(term);
        }).toList()..sort((a, b) {
          final stA = library.status(a['Id'] as String);
          final stB = library.status(b['Id'] as String);
          final byStatus = _statusOrder(stA).compareTo(_statusOrder(stB));
          if (byStatus != 0) return byStatus;
          if (stA == 'watching') {
            return (lastOpened[b['Id']] ?? 0).compareTo(
              lastOpened[a['Id']] ?? 0,
            );
          }
          return (a['Name'] as String? ?? '').toLowerCase().compareTo(
            (b['Name'] as String? ?? '').toLowerCase(),
          );
        });

    final featured = watching.isNotEmpty && section == 'Тайтлы'
        ? watching.first
        : null;

    final grouped = <MapEntry<String, List<Fields>>>[];
    if (showCollections) {
      final buckets = <String, List<Fields>>{};
      for (final item in shown) {
        final key = (item['Collection'] as String? ?? '').trim();
        (buckets[key] ??= []).add(item);
      }
      final keys = buckets.keys.toList()
        ..sort((a, b) {
          if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
          return a.toLowerCase().compareTo(b.toLowerCase());
        });
      for (final key in keys) {
        grouped.add(MapEntry(key, buckets[key]!));
      }
    }

    return Stack(
      children: [
        ScrolledHeaderColumn(
          header: (scrolled) => LettSubpageHeader(
            title: 'Очередь просмотра',
            scrolled: scrolled,
            back: false,
            alwaysRaised: true,
            actions: [
              IconButton(
                tooltip: 'Добавить тайтл',
                color: lt.accent,
                onPressed: withHaptic(_addTitle),
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          body: Builder(
            builder: (context) => RefreshIndicator(
              edgeOffset: HeaderInset.of(context),
              onRefresh: () {
                hapticLight();
                return library.sync();
              },
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        lettPageGutter,
                        8 + HeaderInset.of(context),
                        lettPageGutter,
                        8,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${watching.length} смотрю  ·  $planned в планах',
                            style: TextStyle(color: lt.dim, fontSize: 13),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _searchController,
                            onChanged: (value) => setState(() => query = value),
                            decoration: InputDecoration(
                              hintText: 'Найти в списке',
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                color: lt.dim,
                              ),
                              suffixIcon: query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Очистить поиск',
                                      onPressed: withHaptic(() {
                                        _searchController.clear();
                                        setState(() => query = '');
                                      }),
                                      icon: Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                        color: lt.dim,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 7,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _modeChip(
                                context,
                                label: 'Все',
                                selected: !showCollections,
                                onTap: tapHaptic(
                                  () => setState(() => showCollections = false),
                                ),
                              ),
                              _modeChip(
                                context,
                                label: 'Подборки',
                                selected: showCollections,
                                onTap: tapHaptic(
                                  () => setState(() => showCollections = true),
                                ),
                              ),
                              _choices(
                                context,
                                'Раздел',
                                section,
                                const ['Тайтлы', 'Чтение', 'Ссылки'],
                                (value) => setState(() {
                                  section = value;
                                  filter = 'all';
                                  collection = null;
                                }),
                              ),
                              if (!showCollections && collections.isNotEmpty)
                                _choices(
                                  context,
                                  'Подборка',
                                  selectedGroup ?? 'Все подборки',
                                  ['Все подборки', ...collections],
                                  (value) => setState(
                                    () => collection = value == 'Все подборки'
                                        ? null
                                        : value,
                                  ),
                                ),
                            ],
                          ),
                          if (section == 'Тайтлы') ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final item in {
                                  'all': 'Все статусы',
                                  ...statuses,
                                }.entries)
                                  _statusFilterChip(
                                    context,
                                    label: item.value,
                                    selected: filter == item.key,
                                    onTap: tapHaptic(
                                      () => setState(() => filter = item.key),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          if (titles.isEmpty) ...[
                            const SizedBox(height: 16),
                            Card(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(22),
                                side: BorderSide(color: lt.edge),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(17),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Перенеси свою очередь с компьютера',
                                      style: TextStyle(
                                        color: lt.ink,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Укажи адрес и ключ моста или добавь первый тайтл.',
                                      style: TextStyle(color: lt.dim),
                                    ),
                                    const SizedBox(height: 11),
                                    PressScale(
                                      child: FilledButton.tonalIcon(
                                        onPressed: withHaptic(_openBridge),
                                        icon: const Icon(Icons.cloud_outlined),
                                        label: const Text('Подключить мост'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ] else if (shown.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 20),
                              child: Text(
                                term.isNotEmpty
                                    ? 'Ничего не найдено.'
                                    : 'В этом списке пока пусто.',
                                style: TextStyle(color: lt.dim),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (shown.isNotEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        lettPageGutter,
                        2,
                        lettPageGutter,
                        featured != null ? 108 : 20,
                      ),
                      sliver: showCollections
                          ? SliverList.builder(
                              itemCount: grouped.length,
                              itemBuilder: (context, index) {
                                final group = grouped[index];
                                return _collectionCard(
                                  context,
                                  group.key,
                                  group.value,
                                  forceExpanded: term.isNotEmpty,
                                );
                              },
                            )
                          : SliverList.builder(
                              itemCount: shown.length,
                              itemBuilder: (context, index) => _titleRow(
                                context,
                                shown[index],
                                insideFolder: false,
                              ),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (featured != null)
          Positioned(
            left: lettPageGutter,
            right: lettPageGutter,
            bottom: 10,
            child: _FloatingContinueCard(
              key: ValueKey('continue-${featured['Id']}'),
              library: library,
              title: featured,
              expanded: expandedContinueTitleId == featured['Id'],
              onToggleExpanded: () => setState(() {
                final id = featured['Id'] as String;
                expandedContinueTitleId = expandedContinueTitleId == id
                    ? null
                    : id;
              }),
              onContinue: () => _detail(featured),
            ),
          ),
      ],
    );
  }

  Widget _modeChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final lt = context.lt;
    return PressScale(
      child: Material(
        color: selected ? lt.accent : lt.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: withHaptic(onTap),
          borderRadius: BorderRadius.circular(14),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? lt.accent : lt.edge),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? lt.darkInk : lt.ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusFilterChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final lt = context.lt;
    return PressScale(
      child: Material(
        color: selected ? lt.raised : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: withHaptic(onTap),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? lt.accent : lt.edge),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? lt.ink : lt.dim,
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _collectionCard(
    BuildContext context,
    String folderName,
    List<Fields> items, {
    required bool forceExpanded,
  }) {
    final lt = context.lt;
    final key = '$section::$folderName';
    final isExpanded = forceExpanded || expandedCollections.contains(key);
    final unnamed = folderName.isEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: lt.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: lt.edge),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PressScale(
              downScale: 0.99,
              child: InkWell(
                onTap: withHaptic(
                  () => setState(() {
                    if (expandedCollections.contains(key)) {
                      expandedCollections.remove(key);
                    } else {
                      expandedCollections.add(key);
                    }
                  }),
                ),
                onLongPress: withHaptic(
                  () => showCollectionActionsSheet(
                    context,
                    library,
                    folderName,
                    section,
                  ),
                  hapticMedium,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                  child: Row(
                    children: [
                      Icon(
                        isExpanded
                            ? Icons.folder_open_rounded
                            : Icons.folder_outlined,
                        size: 20,
                        color: unnamed ? lt.dim : lt.accent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          unnamed ? 'Без подборки' : folderName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: lt.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: lt.raised,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${items.length}',
                          style: TextStyle(
                            color: lt.dim,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: isExpanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: 20,
                          color: lt.dim,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Действия с подборкой',
                        visualDensity: VisualDensity.compact,
                        onPressed: withHaptic(
                          () => showCollectionActionsSheet(
                            context,
                            library,
                            folderName,
                            section,
                          ),
                        ),
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          size: 20,
                          color: lt.dim,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: isExpanded
                  ? Column(
                      children: [
                        Divider(color: lt.edge, height: 1),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                          child: Column(
                            children: [
                              for (final item in items)
                                _titleRow(context, item, insideFolder: true),
                            ],
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _titleRow(
    BuildContext context,
    Fields title, {
    required bool insideFolder,
  }) {
    final lt = context.lt;
    final titleId = title['Id'] as String;
    final count = library.releasedCount(title);
    final seen = library.seen(title);
    final st = library.status(titleId);
    final statusText = statuses[st] ?? 'В планах';
    final sequelTicks = title['SequelDate'] as int? ?? 0;
    final metaParts = <String>[
      if (title['Kind'] is String && (title['Kind'] as String).isNotEmpty)
        title['Kind'] as String,
      if (!insideFolder &&
          title['Collection'] is String &&
          (title['Collection'] as String).isNotEmpty)
        title['Collection'] as String,
      if (title['Year'] is String && (title['Year'] as String).isNotEmpty)
        title['Year'] as String,
    ];

    return PressScale(
      downScale: 0.99,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: withHaptic(() => _detail(title)),
          onLongPress: withHaptic(() => _showTitleActions(title), hapticMedium),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            child: Row(
              children: [
                CachedPoster(
                  url: title['Poster'] as String?,
                  width: insideFolder ? 36 : 42,
                  height: insideFolder ? 48 : 56,
                  radius: 10,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title['Name'] as String? ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: lt.ink,
                          fontSize: insideFolder ? 14 : 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (metaParts.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          metaParts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: lt.dim, fontSize: 12),
                        ),
                      ],
                      if (sequelTicks > 0) ...[
                        const SizedBox(height: 3),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.notifications_active_outlined,
                              size: 12,
                              color: lt.accent,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '${formatShortDate(fromTicks(sequelTicks))} · ${sequelCountdownLabel(fromTicks(sequelTicks))}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: lt.accent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (section == 'Тайтлы')
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: st == 'watching'
                              ? lt.accent.withValues(alpha: 0.16)
                              : lt.raised,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          count > 0 ? '$seen / $count' : statusText,
                          style: TextStyle(
                            color: st == 'watching' ? lt.accent : lt.dim,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (count > 0) ...[
                        const SizedBox(height: 5),
                        SizedBox(
                          width: 48,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: seen / count,
                              minHeight: 3.5,
                              backgroundColor: lt.hover,
                              color: lt.accent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  )
                else
                  Icon(Icons.chevron_right_rounded, size: 18, color: lt.quiet),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showTitleActions(Fields title) async {
    final titleId = title['Id'] as String;
    final count = library.releasedCount(title);
    final seen = library.seen(title);
    final st = statuses[library.status(titleId)] ?? 'В планах';
    final next = library.next(title);
    final meta = [
      title['Kind'],
      title['Collection'],
      title['Year'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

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
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CachedPoster(
                        url: title['Poster'] as String?,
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
                              title['Name'] as String? ?? '',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: lt.ink,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (meta.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                meta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: lt.dim, fontSize: 12),
                              ),
                            ],
                            if (category(title) == 'Тайтлы') ...[
                              const SizedBox(height: 4),
                              Text(
                                count > 0 ? '$st · $seen / $count' : st,
                                style: TextStyle(color: lt.dim, fontSize: 12),
                              ),
                              if (next != null)
                                Text(
                                  episodeLabel(next),
                                  style: TextStyle(
                                    color: lt.accent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Divider(color: lt.edge, height: 1),
                const SizedBox(height: 6),
                _menuTile(
                  sheetContext,
                  icon: Icons.edit_outlined,
                  label: 'Редактировать тайтл',
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'edit')),
                ),
                _menuTile(
                  sheetContext,
                  icon: Icons.notifications_active_outlined,
                  label: 'Дата продолжения',
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'sequel')),
                ),
                _menuTile(
                  sheetContext,
                  icon: Icons.open_in_full_rounded,
                  label: 'Открыть карточку',
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'open')),
                ),
                _menuTile(
                  sheetContext,
                  icon: Icons.delete_outline_rounded,
                  label: 'Удалить',
                  destructive: true,
                  onTap: tapHaptic(() => Navigator.pop(sheetContext, 'delete')),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null || !mounted) return;
    switch (action) {
      case 'edit':
        await showEditTitleSheet(context, library, title);
      case 'sequel':
        await showSequelDateDialog(context, library, title);
      case 'open':
        _detail(title);
      case 'delete':
        final ok = await showConfirmDialog(
          context,
          title: 'Удалить «${title['Name']}»?',
          confirmLabel: 'Удалить',
          destructive: true,
        );
        if (!ok || !mounted) return;
        library.removeTitle(titleId);
        showTopToast(context, 'Тайтл удалён из очереди.');
    }
  }

  Widget _menuTile(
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

  void _detail(Fields title) {
    if (category(title) == 'Тайтлы') library.opened(title);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TitlePage(library: library, id: title['Id'] as String),
      ),
    );
  }

  void _addTitle() async {
    final title = await Navigator.of(context)
        .push<Fields>(MaterialPageRoute(builder: (_) => const CatalogPage()));
    if (title == null || !mounted) return;
    library.putTitle(title);
    setState(() {
      section = 'Тайтлы';
      collection = null;
      filter = 'all';
      query = '';
      _searchController.clear();
    });
    showTopToast(context, 'Добавлено в очередь.');
    _detail(title);
  }

  Widget _tasks(BuildContext context) {
    final lt = context.lt;
    final tasks = library.tasks;
    final open = tasks.where((task) => task['Done'] != true).toList()
      ..sort((a, b) {
        final dueA = a['Due'] as int? ?? 0;
        final dueB = b['Due'] as int? ?? 0;
        if (dueA == 0 && dueB == 0) return 0;
        if (dueA == 0) return 1;
        if (dueB == 0) return -1;
        return dueA.compareTo(dueB);
      });
    final done = tasks.where((task) => task['Done'] == true).toList();

    return ScrolledHeaderColumn(
      key: const ValueKey('tasks-header'),
      header: (scrolled) => LettSubpageHeader(
        title: 'Дела',
        scrolled: scrolled,
        back: false,
        alwaysRaised: true,
        actions: [
          IconButton(
            tooltip: 'Добавить дело',
            color: lt.accent,
            onPressed: withHaptic(() => _editTask()),
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: Builder(
        builder: (context) => ListView(
          padding: EdgeInsets.fromLTRB(17, 8 + HeaderInset.of(context), 17, 20),
          children: [
            Text(
              '${open.length} открыто  ·  ${done.length} выполнено',
              style: TextStyle(color: lt.dim, fontSize: 13),
            ),
            const SizedBox(height: 12),
            if (tasks.isEmpty)
              Text(
                'Добавь первое дело и время напоминания.',
                style: TextStyle(color: lt.dim),
              ),
            for (final task in open) _taskCard(context, task),
            if (done.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 14, 0, 8),
                child: Text(
                  'Выполнено',
                  style: TextStyle(
                    color: lt.dim,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (final task in done) _taskCard(context, task),
            ],
          ],
        ),
      ),
    );
  }

  Widget _taskCard(BuildContext context, Fields task) {
    final lt = context.lt;
    final isDone = task['Done'] == true;
    final due = task['Due'] as int? ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: PressScale(
        downScale: 0.99,
        child: Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: lt.edge),
          ),
          child: ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            onTap: withHaptic(() => _editTask(task)),
            leading: Checkbox(
              value: isDone,
              onChanged: withHapticValue((value) {
                library.putTask({...task, 'Done': value == true});
                showTopToast(
                  context,
                  value == true ? 'Дело выполнено.' : 'Дело возвращено.',
                );
              }, hapticMedium),
            ),
            title: Text(
              task['Name'] as String? ?? '',
              style: TextStyle(
                color: isDone ? lt.dim : lt.ink,
                fontWeight: FontWeight.w600,
                decoration: isDone ? TextDecoration.lineThrough : null,
              ),
            ),
            subtitle: Text(
              due == 0 ? 'Без напоминания' : formatDate(fromTicks(due)),
              style: TextStyle(
                color: due > 0 && !isDone ? lt.accent : lt.dim,
                fontSize: 12,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editTask([Fields? task]) async {
    final edit = await showModalBottomSheet<Fields>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.lt.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => TaskEditor(task: task),
    );
    if (edit == null || !mounted) return;
    if (edit['removed'] == true) {
      final ok = await showConfirmDialog(
        context,
        title: 'Удалить дело «${task!['Name']}»?',
        confirmLabel: 'Удалить',
        destructive: true,
      );
      if (ok && mounted) {
        library.removeTask(task['Id'] as String);
        showTopToast(context, 'Дело удалено.');
      }
      return;
    }
    if ((edit['Due'] as int?) != null && edit['Due'] != 0) await enableAlerts();
    library.putTask(edit);
    if (mounted) {
      showTopToast(
        context,
        task == null ? 'Дело добавлено.' : 'Дело обновлено.',
      );
    }
  }

  Widget _stats(BuildContext context) {
    final lt = context.lt;
    final history = library.history
      ..sort((a, b) => (b['At'] as int).compareTo(a['At'] as int));
    final watchedCount = history
        .where((entry) => entry['Action'] == 'watched')
        .length;
    final minutes = library.totalWatchedMinutes();
    final opens = history.where((entry) => entry['Action'] == 'opened').length;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dayMinutes = List<int>.filled(7, 0);
    final dayWatched = List<int>.filled(7, 0);
    for (final entry in history) {
      final action = entry['Action'] as String?;
      if (action != 'watched' && action != 'time') continue;
      final at = fromTicks(entry['At'] as int);
      final dayOnly = DateTime(at.year, at.month, at.day);
      final offset = dayOnly.difference(today).inDays + 6;
      if (offset < 0 || offset >= 7) continue;
      final mins = entry['Minutes'] as int? ?? 0;
      if (action == 'watched') {
        dayWatched[offset]++;
        dayMinutes[offset] += mins;
      } else {
        dayMinutes[offset] += mins;
      }
    }
    final useMinutesAxis = dayMinutes.any((m) => m > 0);
    final dayValues = List<int>.generate(
      7,
      (i) => useMinutesAxis
          ? (dayMinutes[i] > 0 ? dayMinutes[i] : dayWatched[i])
          : dayWatched[i],
    );
    final maxValue = math.max(1, dayValues.reduce(math.max));
    const weekdays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

    final timeDisplay = minutes >= 60
        ? '${minutes ~/ 60}ч ${(minutes % 60).toString().padLeft(2, '0')}м'
        : '$minutes';

    final queueTime = library.queueMinutes();
    return ScrolledHeaderColumn(
      key: const ValueKey('stats-header'),
      header: (scrolled) => LettSubpageHeader(
        title: 'Статистика',
        scrolled: scrolled,
        back: false,
        alwaysRaised: true,
      ),
      body: Builder(
        builder: (context) => ListView(
          padding: EdgeInsets.fromLTRB(17, 8 + HeaderInset.of(context), 17, 20),
          children: [
            Text(
              'История просмотра',
              style: TextStyle(color: lt.dim, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _metric(context, '$watchedCount', 'Серий'),
                const SizedBox(width: 8),
                _metric(
                  context,
                  timeDisplay,
                  minutes >= 60 ? 'Просмотрено' : 'Минут',
                ),
                const SizedBox(width: 8),
                _metric(context, '$opens', 'Открытий'),
              ],
            ),
            const SizedBox(height: lettSectionGap),
            Text(
              'В очереди просмотра',
              style: TextStyle(
                color: lt.ink,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _metric(context, '${queueTime.total} мин', 'Всего'),
                const SizedBox(width: 8),
                _metric(context, '${queueTime.remaining} мин', 'Осталось'),
              ],
            ),
            if (queueTime.incomplete)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'По известному хронометражу и числу серий.',
                  style: TextStyle(color: lt.dim, fontSize: 12),
                ),
              ),
            const SizedBox(height: lettSectionGap),
            Text(
              'Последние 7 дней',
              style: TextStyle(
                color: lt.ink,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Card(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: lt.edge),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(
                        child: _dayBar(
                          context,
                          label:
                              weekdays[today
                                      .subtract(Duration(days: 6 - i))
                                      .weekday -
                                  1],
                          valueLabel: useMinutesAxis
                              ? (dayMinutes[i] > 0
                                    ? '${dayMinutes[i]}м'
                                    : dayWatched[i] > 0
                                    ? '${dayWatched[i]}с'
                                    : '0')
                              : '${dayWatched[i]}',
                          ratio: dayValues[i] / maxValue,
                          active: dayValues[i] > 0,
                          isToday: i == 6,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: lettSectionGap),
            Text(
              'Недавнее',
              style: TextStyle(
                color: lt.ink,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (history.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'История появится после открытия тайтла.',
                  style: TextStyle(color: lt.dim),
                ),
              ),
            for (final entry in history.take(30)) _recentRow(context, entry),
          ],
        ),
      ),
    );
  }

  Widget _dayBar(
    BuildContext context, {
    required String label,
    required String valueLabel,
    required double ratio,
    required bool active,
    required bool isToday,
  }) {
    final lt = context.lt;
    const barHeight = 82.0;
    final fillHeight = active ? math.max(6.0, ratio * barHeight) : 4.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          valueLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: active ? lt.ink : lt.quiet,
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: 24,
          height: barHeight,
          decoration: BoxDecoration(
            color: lt.raised,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.bottomCenter,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: 24,
            height: fillHeight,
            decoration: BoxDecoration(
              color: active ? lt.accent : lt.edge,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: TextStyle(
            color: isToday ? lt.accent : lt.dim,
            fontSize: 11.5,
            fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _recentRow(BuildContext context, Fields entry) {
    final lt = context.lt;
    final action = entry['Action'] as String?;
    final mins = entry['Minutes'] as int? ?? 0;
    final actionLabel = switch (action) {
      'watched' => 'Просмотрено',
      'time' => 'Просмотр · $mins мин',
      'link' => 'Открыта ссылка',
      _ => 'Открыто',
    };
    final subtitle = [
      actionLabel,
      if (entry['Description'] is String &&
          (entry['Description'] as String).isNotEmpty)
        entry['Description'] as String,
    ].join(' · ');
    final saved = entry['TitleId'] is String
        ? library.title(entry['TitleId'] as String)
        : null;

    return PressScale(
      downScale: 0.99,
      enabled: saved != null,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 2),
        onTap: withHaptic(saved == null ? null : () => _detail(saved)),
        title: Text(
          entry['TitleName'] as String? ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: lt.ink, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: lt.dim, fontSize: 12),
        ),
        trailing: Text(
          formatDate(fromTicks(entry['At'] as int)),
          style: TextStyle(fontSize: 11, color: lt.dim),
        ),
      ),
    );
  }
}

class _FloatingContinueCard extends StatefulWidget {
  const _FloatingContinueCard({
    required this.library,
    required this.title,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onContinue,
    super.key,
  });

  final MobileLibrary library;
  final Fields title;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final VoidCallback onContinue;

  @override
  State<_FloatingContinueCard> createState() => _FloatingContinueCardState();
}

class _FloatingContinueCardState extends State<_FloatingContinueCard> {
  late final TextEditingController _notesController = TextEditingController(
    text: widget.title['Notes'] as String? ?? '',
  );
  final FocusNode _notesFocus = FocusNode();
  Timer? _debounce;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _notesFocus.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant _FloatingContinueCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.title['Notes'] as String? ?? '';
    if (!_notesFocus.hasFocus && !_dirty && _notesController.text != incoming) {
      _notesController.text = incoming;
    }
  }

  void _onFocusChange() {
    if (!_notesFocus.hasFocus) _commitNotes();
  }

  void _onNotesChanged(String _) {
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _commitNotes);
  }

  void _commitNotes() {
    _debounce?.cancel();
    if (!_dirty) return;
    _dirty = false;
    final trimmed = _notesController.text.trim();
    final current = (widget.title['Notes'] as String? ?? '').trim();
    if (trimmed == current) return;
    widget.library.setTitleNotes(
      widget.title['Id'] as String,
      trimmed.isEmpty ? null : trimmed,
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _notesFocus.removeListener(_onFocusChange);
    _notesFocus.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final title = widget.title;
    final next = widget.library.next(title);
    final count = widget.library.releasedCount(title);
    final seen = widget.library.seen(title);
    final sequelTicks = title['SequelDate'] as int? ?? 0;
    final sequelDate = sequelTicks > 0 ? fromTicks(sequelTicks) : null;
    final meta = [
      title['Kind'],
      title['Year'],
      title['Collection'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    final subLabel = next != null
        ? episodeLabel(next)
        : meta.isNotEmpty
        ? meta
        : 'Продолжить просмотр';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: lt.surface,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: lt.isLight ? 0.14 : 0.42),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AnimatedSize(
                duration: const Duration(milliseconds: 190),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: widget.expanded
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (meta.isNotEmpty)
                              Text(
                                meta,
                                style: TextStyle(color: lt.dim, fontSize: 12),
                              ),
                            Text(
                              count > 0 ? 'Смотрю · $seen / $count' : 'Смотрю',
                              style: TextStyle(color: lt.dim, fontSize: 12),
                            ),
                            if (next != null &&
                                next['Name'] is String &&
                                (next['Name'] as String).isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                next['Name'] as String,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: lt.ink,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            TextField(
                              controller: _notesController,
                              focusNode: _notesFocus,
                              onChanged: _onNotesChanged,
                              onEditingComplete: _commitNotes,
                              minLines: 2,
                              maxLines: 3,
                              maxLength: 1000,
                              style: TextStyle(color: lt.ink, fontSize: 13),
                              decoration: InputDecoration(
                                hintText: 'Заметки к тайтлу…',
                                counterText: '',
                                fillColor: lt.raised,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                PressScale(
                                  child: Material(
                                    color: lt.raised,
                                    borderRadius: BorderRadius.circular(12),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: withHaptic(
                                        () => showSequelDateDialog(
                                          context,
                                          widget.library,
                                          title,
                                        ),
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 11,
                                          vertical: 7,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons
                                                  .notifications_active_outlined,
                                              size: 15,
                                              color: sequelDate != null
                                                  ? lt.accent
                                                  : lt.ink,
                                            ),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                sequelDate != null
                                                    ? 'Продолжение · ${formatShortDate(sequelDate)}'
                                                    : 'Продолжение будет',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: lt.ink,
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (sequelDate != null)
                                  Text(
                                    sequelCountdownLabel(sequelDate),
                                    style: TextStyle(
                                      color: lt.dim,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              Row(
                children: [
                  Expanded(
                    child: PressScale(
                      downScale: 0.98,
                      child: Tooltip(
                        message: 'Сведения о тайтле',
                        child: Material(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('continue-toggle'),
                            onTap: withHaptic(widget.onToggleExpanded),
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 3,
                              ),
                              child: Row(
                                children: [
                                  CachedPoster(
                                    url: title['Poster'] as String?,
                                    width: 36,
                                    height: 46,
                                    radius: 10,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          title['Name'] as String? ?? '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: lt.ink,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          subLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: lt.dim,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    widget.expanded
                                        ? Icons.keyboard_arrow_down_rounded
                                        : Icons.keyboard_arrow_up_rounded,
                                    size: 18,
                                    color: lt.dim,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PressScale(
                    child: Material(
                      color: lt.accent,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: withHaptic(widget.onContinue),
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                                color: lt.darkInk,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Продолжить',
                                style: TextStyle(
                                  color: lt.darkInk,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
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
      ),
    );
  }
}

class TitlePage extends StatefulWidget {
  const TitlePage({required this.library, required this.id, super.key});
  final MobileLibrary library;
  final String id;

  @override
  State<TitlePage> createState() => _TitlePageState();
}

class _TitlePageState extends State<TitlePage> {
  int? selectedSeason;
  String? selectedEpisode;
  late final TextEditingController _notesController = TextEditingController(
    text: widget.library.title(widget.id)?['Notes'] as String? ?? '',
  );
  final FocusNode _notesFocus = FocusNode();
  Timer? _notesDebounce;
  bool _notesDirty = false;
  MobileLibrary get library => widget.library;

  @override
  void initState() {
    super.initState();
    _notesFocus.addListener(_onNotesFocus);
  }

  void _onNotesFocus() {
    if (!_notesFocus.hasFocus) _commitNotes();
  }

  void _onNotesChanged(String _) {
    _notesDirty = true;
    _notesDebounce?.cancel();
    _notesDebounce = Timer(const Duration(milliseconds: 450), _commitNotes);
  }

  void _commitNotes() {
    _notesDebounce?.cancel();
    if (!_notesDirty) return;
    _notesDirty = false;
    final current = (library.title(widget.id)?['Notes'] as String? ?? '')
        .trim();
    final next = _notesController.text.trim();
    if (next == current) return;
    library.setTitleNotes(widget.id, next.isEmpty ? null : next);
  }

  @override
  void dispose() {
    _notesDebounce?.cancel();
    _notesFocus.removeListener(_onNotesFocus);
    _notesFocus.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final lt = context.lt;
      final title = library.title(widget.id);
      if (title == null) {
        return Scaffold(
          body: ScrolledHeaderColumn(
            header: (scrolled) => LettSubpageHeader(
              title: 'Тайтл',
              scrolled: scrolled,
              alwaysRaised: true,
            ),
            body: Center(
              child: Text(
                'Тайтл удалён из очереди.',
                style: TextStyle(color: lt.dim),
              ),
            ),
          ),
        );
      }

      final storedNotes = title['Notes'] as String? ?? '';
      if (!_notesFocus.hasFocus &&
          !_notesDirty &&
          _notesController.text != storedNotes) {
        _notesController.text = storedNotes;
      }

      final video = category(title) == 'Тайтлы';
      final episodes = library.releasedEpisodes(title);
      final requiredCount = library.releasedCount(title);
      final seenCount = library.seen(title);
      final releaseSummary = library.releaseSummary(title);
      final seasons = episodes
          .map((entry) => entry['Season'] as int)
          .toSet()
          .toList();
      final next = library.next(title);
      final season = seasons.contains(selectedSeason)
          ? selectedSeason
          : next?['Season'] ?? seasons.firstOrNull;
      final available = episodes
          .where((episode) => episode['Season'] == season)
          .toList();
      final picked =
          available
              .where((episode) => episode['Key'] == selectedEpisode)
              .firstOrNull ??
          available
              .where((episode) => !library.watched(widget.id, episode['Key']))
              .firstOrNull ??
          available.firstOrNull;
      final link = title['SourceUrl'] ?? title['Link'];
      final currentStatus = statuses.containsKey(library.status(widget.id))
          ? library.status(widget.id)
          : 'planned';
      final sequelTicks = title['SequelDate'] as int? ?? 0;
      final sequelDate = sequelTicks > 0 ? fromTicks(sequelTicks) : null;

      return Scaffold(
        body: ScrolledHeaderColumn(
          header: (scrolled) => LettSubpageHeader(
            title: title['Kind'] as String? ?? 'Тайтл',
            scrolled: scrolled,
            alwaysRaised: true,
            actions: [
              IconButton(
                tooltip: 'Редактировать тайтл',
                color: lt.ink,
                onPressed: withHaptic(
                  () => showEditTitleSheet(context, library, title),
                ),
                icon: const Icon(Icons.edit_outlined),
              ),
              PopupMenuButton<String>(
                iconColor: lt.ink,
                onSelected: withHapticValue((action) => _edit(title, action)),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'edit',
                    child: Text('Редактировать тайтл'),
                  ),
                  const PopupMenuItem(
                    value: 'sequel',
                    child: Text('Дата продолжения'),
                  ),
                  if (video) ...[
                    const PopupMenuItem(
                      value: 'catalog',
                      child: Text('Найти в каталоге'),
                    ),
                    const PopupMenuItem(
                      value: 'manual',
                      child: Text('Сезоны вручную'),
                    ),
                  ],
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Удалить из очереди'),
                  ),
                ],
              ),
            ],
          ),
          body: Builder(
            builder: (context) => ListView(
              padding: EdgeInsets.fromLTRB(
                17,
                10 + HeaderInset.of(context),
                17,
                28 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                    side: BorderSide(color: lt.edge),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CachedPoster(
                          url: title['Poster'] as String?,
                          width: 76,
                          height: 108,
                          radius: 14,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title['Name'] as String? ?? '',
                                style: TextStyle(
                                  color: lt.ink,
                                  fontSize: 22,
                                  height: 1.15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                [
                                      title['Year'],
                                      title['Collection'],
                                      title['Kind'],
                                    ]
                                    .whereType<String>()
                                    .where((s) => s.isNotEmpty)
                                    .join(' · '),
                                style: TextStyle(color: lt.dim, fontSize: 12.5),
                              ),
                              if (video &&
                                  (requiredCount > 0 ||
                                      releaseSummary != null)) ...[
                                if (requiredCount > 0) ...[
                                  const SizedBox(height: 10),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(9),
                                    child: LinearProgressIndicator(
                                      value: seenCount / requiredCount,
                                      minHeight: 6,
                                      backgroundColor: lt.raised,
                                      color: lt.accent,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    '$seenCount из $requiredCount',
                                    style: TextStyle(
                                      color: lt.dim,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                                if (releaseSummary != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    releaseSummary,
                                    style: TextStyle(
                                      color: lt.dim,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                if (video) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in statuses.entries)
                        PressScale(
                          child: Material(
                            color: currentStatus == entry.key
                                ? lt.accent
                                : lt.surface,
                            borderRadius: BorderRadius.circular(14),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: withHaptic(
                                () => library.setStatus(widget.id, entry.key),
                              ),
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: currentStatus == entry.key
                                        ? lt.accent
                                        : lt.edge,
                                  ),
                                ),
                                child: Text(
                                  entry.value,
                                  style: TextStyle(
                                    color: currentStatus == entry.key
                                        ? lt.darkInk
                                        : lt.ink,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                ],
                PressScale(
                  downScale: 0.99,
                  child: Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(color: lt.edge),
                    ),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                      leading: Icon(
                        Icons.notifications_active_outlined,
                        color: sequelDate != null ? lt.accent : lt.dim,
                      ),
                      title: Text(
                        sequelDate != null
                            ? 'Продолжение · ${formatShortDate(sequelDate)}'
                            : 'Продолжение будет',
                        style: TextStyle(
                          color: lt.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        sequelDate != null
                            ? sequelCountdownLabel(sequelDate)
                            : 'Напомнить за 3 дня до выхода',
                        style: TextStyle(
                          color: sequelDate != null ? lt.accent : lt.dim,
                          fontSize: 12,
                        ),
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: lt.quiet,
                      ),
                      onTap: withHaptic(
                        () => showSequelDateDialog(context, library, title),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(color: lt.edge),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Заметки',
                          style: TextStyle(
                            color: lt.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _notesController,
                          focusNode: _notesFocus,
                          onChanged: _onNotesChanged,
                          onEditingComplete: _commitNotes,
                          minLines: 2,
                          maxLines: 5,
                          maxLength: 1000,
                          decoration: InputDecoration(
                            hintText: 'Заметки к тайтлу…',
                            fillColor: lt.raised,
                            counterText: '',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (video) ...[
                  const SizedBox(height: 18),
                  Text(
                    'Эпизоды',
                    style: TextStyle(
                      color: lt.ink,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (picked == null) ...[
                    Text(
                      'Привяжи каталог или задай количество серий.',
                      style: TextStyle(color: lt.dim),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        PressScale(
                          child: FilledButton.tonal(
                            onPressed: withHaptic(
                              () => _edit(title, 'catalog'),
                            ),
                            child: const Text('Найти в каталоге'),
                          ),
                        ),
                        PressScale(
                          child: TextButton(
                            onPressed: withHaptic(() => _edit(title, 'manual')),
                            child: const Text('Сезоны вручную'),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    DropdownButtonFormField<int>(
                      key: ValueKey(season),
                      initialValue: season,
                      menuMaxHeight: 290,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Сезон'),
                      items: [
                        for (final item in seasons)
                          DropdownMenuItem(
                            value: item,
                            child: Text(
                              library.seasonLabel(title, item),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: withHapticValue(
                        (value) => setState(() {
                          selectedSeason = value;
                          selectedEpisode = null;
                        }),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      key: ValueKey(picked['Key']),
                      initialValue: picked['Key'] as String,
                      menuMaxHeight: 335,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Серия'),
                      items: [
                        for (final item in available)
                          DropdownMenuItem(
                            value: item['Key'] as String,
                            child: Text(
                              [
                                episodeLabel(item),
                                item['Name'],
                              ].whereType<String>().join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: withHapticValue(
                        (value) => setState(() => selectedEpisode = value),
                      ),
                    ),
                    const SizedBox(height: 12),
                    PressScale(
                      child: FilledButton.icon(
                        onPressed: withHaptic(() {
                          final seen = library.watched(
                            widget.id,
                            picked['Key'],
                          );
                          library.mark(title, picked, !seen);
                          setState(() {
                            selectedSeason = seen ? season : null;
                            selectedEpisode = seen
                                ? picked['Key'] as String
                                : null;
                          });
                          showTopToast(
                            context,
                            seen
                                ? 'Отметка снята.'
                                : 'Отмечено: ${episodeLabel(picked)}.',
                          );
                        }),
                        icon: const Icon(Icons.check_rounded),
                        label: Text(
                          library.watched(widget.id, picked['Key'])
                              ? 'Снять отметку'
                              : 'Серия просмотрена',
                        ),
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (link is String && link.isNotEmpty)
                      PressScale(
                        child: TextButton.icon(
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: const Text('Открыть ссылку'),
                          onPressed: withHaptic(() => _launch(link)),
                        ),
                      ),
                    if (title['CatalogUrl'] is String &&
                        (title['CatalogUrl'] as String).isNotEmpty)
                      PressScale(
                        child: TextButton(
                          onPressed: withHaptic(
                            () => _launch(title['CatalogUrl'] as String),
                          ),
                          child: const Text('Карточка TVmaze'),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Future<void> _launch(String address) async {
    try {
      await device.invokeMethod<void>('openUrl', address);
    } catch (_) {
      if (mounted) {
        showTopToast(context, 'Не удалось открыть ссылку.', error: true);
      }
    }
  }

  Future<void> _edit(Fields title, String action) async {
    switch (action) {
      case 'catalog':
        final found = await Navigator.of(context).push<Fields>(
          MaterialPageRoute(builder: (_) => CatalogPage(existing: title)),
        );
        if (found != null && mounted) {
          library.replaceTitle(found, matchEpisodes: true);
          showTopToast(context, 'Список серий обновлён.');
        }
      case 'edit':
        await showEditTitleSheet(context, library, title);
      case 'sequel':
        await showSequelDateDialog(context, library, title);
      case 'manual':
        final result = await showDialog<List<int>>(
          context: context,
          builder: (_) => const _ManualSeasonsDialog(),
        );
        if (result == null || !mounted) return;
        final episodes = <Fields>[
          for (var index = 0; index < result.length; index++)
            for (var number = 1; number <= result[index]; number++)
              {
                'Key': 'manual:${index + 1}:$number',
                'Season': index + 1,
                'Number': number,
                'Name': null,
                'Date': null,
                'Minutes': 0,
              },
        ];
        library.replaceTitle({
          ...title,
          'Episodes': episodes,
          'WatchParts': const <Fields>[],
          'ManualEpisodes': true,
        }, matchEpisodes: true);
        showTopToast(context, 'Сезоны сохранены.');
      case 'delete':
        final confirm = await showConfirmDialog(
          context,
          title: 'Удалить «${title['Name']}»?',
          confirmLabel: 'Удалить',
          destructive: true,
        );
        if (!confirm || !mounted) return;
        library.removeTitle(widget.id);
        showTopToast(context, 'Тайтл удалён из очереди.');
        Navigator.of(context).pop();
    }
  }
}

class _ManualSeasonsDialog extends StatefulWidget {
  const _ManualSeasonsDialog();

  @override
  State<_ManualSeasonsDialog> createState() => _ManualSeasonsDialogState();
}

class _ManualSeasonsDialogState extends State<_ManualSeasonsDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final counts = _controller.text
        .trim()
        .split(',')
        .map((part) => int.tryParse(part.trim()) ?? 0)
        .toList();
    if (counts.any((count) => count < 1 || count > 1000) ||
        counts.fold(0, (a, b) => a + b) > 5000) {
      setState(
        () => _error = 'Укажи от 1 до 1000 серий на сезон и до 5000 всего.',
      );
      return;
    }
    Navigator.of(context).pop(counts);
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return AlertDialog(
      backgroundColor: lt.surface,
      title: Text('Сезоны вручную', style: TextStyle(color: lt.ink)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Количество серий в каждом сезоне через запятую, например 12, 24.',
                style: TextStyle(color: lt.dim, fontSize: 13),
              ),
            ),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.text,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: 'Серии по сезонам',
                fillColor: lt.raised,
              ),
            ),
            if (_error case final err?) ...[
              const SizedBox(height: 8),
              Text(err, style: TextStyle(color: lt.error, fontSize: 12.5)),
            ],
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
            onPressed: withHaptic(_save),
            child: const Text('Сохранить'),
          ),
        ),
      ],
    );
  }
}

Widget _choices(
  BuildContext context,
  String label,
  String selected,
  List<String> options,
  ValueChanged<String> onChange,
) {
  final lt = context.lt;
  return PopupMenuButton<String>(
    tooltip: label,
    onSelected: withHapticValue(onChange),
    itemBuilder: (_) => options
        .map((name) => PopupMenuItem(value: name, child: Text(name)))
        .toList(),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: lt.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: lt.edge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            selected,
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
  );
}

Widget _metric(BuildContext context, String count, String label) {
  final lt = context.lt;
  return Expanded(
    child: Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: lt.edge),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              count,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: lt.ink,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: lt.dim, fontSize: 12)),
          ],
        ),
      ),
    ),
  );
}

// Preserved Cover widget API for catalog.dart, backed by CachedPoster.
class Cover extends StatelessWidget {
  const Cover({
    required this.title,
    this.width = 39,
    this.height = 52,
    this.radius = 10,
    super.key,
  });

  final Fields title;
  final double width, height, radius;

  @override
  Widget build(BuildContext context) => CachedPoster(
    url: title['Poster'] as String?,
    width: width,
    height: height,
    radius: radius,
  );
}

class BridgePage extends StatefulWidget {
  const BridgePage({required this.library, this.qrOffer, super.key});
  final MobileLibrary library;
  final BridgeQrOffer? qrOffer;

  @override
  State<BridgePage> createState() => _BridgePageState();
}

class _BridgePageState extends State<BridgePage> {
  late final address = TextEditingController(text: widget.library.address);
  late final remoteAddress = TextEditingController(
    text: widget.library.remoteAddress,
  );
  late final key = TextEditingController(text: widget.library.key);
  String? formError;
  bool hidden = true;
  bool pairing = false;

  @override
  void initState() {
    super.initState();
    if (widget.qrOffer case final offer?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_confirmQr(offer));
      });
    }
  }

  Future<void> _scanQr() async {
    final offer = await Navigator.of(context).push(
      MaterialPageRoute<BridgeQrOffer>(
        builder: (_) => const PairQrScanner(parse: BridgeQrOffer.parse),
      ),
    );
    if (mounted && offer != null) await _confirmQr(offer);
  }

  Future<void> _confirmQr(BridgeQrOffer offer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Подключить мост?'),
        content: Text(offer.server.toString()),
        actions: [
          TextButton(
            onPressed: withHaptic(() => Navigator.pop(context, false)),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: withHaptic(() => Navigator.pop(context, true)),
            child: const Text('Подключить'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _pair(() async {
      final redeemedKey = await offer.redeem();
      if (mounted) {
        await widget.library.configure(offer.server.toString(), redeemedKey);
      }
    });
  }

  Future<void> _enterCode() async {
    var server = remoteAddress.text.trim();
    if (server.isEmpty) server = address.text.trim();
    var code = '';
    final offer = await showDialog<(String, String)>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Подключить по коду'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: server,
                onChanged: (value) => server = value,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Адрес сервера'),
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (value) => code = value,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 6,
                decoration: const InputDecoration(labelText: 'Код с ПК'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: withHaptic(() => Navigator.pop(context)),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: withHaptic(() => Navigator.pop(context, (server, code))),
            child: const Text('Подключить'),
          ),
        ],
      ),
    );
    if (!mounted || offer == null) return;
    await _pair(() => widget.library.connectWithCode(offer.$1, offer.$2));
  }

  Future<void> _pair(Future<void> Function() connect) async {
    setState(() {
      pairing = true;
      formError = null;
    });
    try {
      await connect();
      if (!mounted) return;
      address.text = widget.library.address;
      remoteAddress.text = widget.library.remoteAddress;
      key.text = widget.library.key;
      if (widget.library.syncError == null) {
        showTopToast(context, 'Синхронизировано.');
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => formError = error.message);
    } finally {
      if (mounted) setState(() => pairing = false);
    }
  }

  @override
  void dispose() {
    address.dispose();
    remoteAddress.dispose();
    key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ScrolledHeaderColumn(
      header: (scrolled) =>
          LettSubpageHeader(title: 'Мост LettList', scrolled: scrolled),
      body: Builder(
        builder: (context) => ListenableBuilder(
          listenable: widget.library,
          builder: (context, _) {
            final lt = context.lt;
            final library = widget.library;
            return ListView(
              padding: EdgeInsets.fromLTRB(
                17,
                12 + HeaderInset.of(context),
                17,
                18 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Text(
                  library.connectionStatus,
                  style: TextStyle(
                    color: lt.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Подключись по QR-коду, коду с ПК или введи адрес и ключ моста.',
                  style: TextStyle(color: lt.dim),
                ),
                const SizedBox(height: 13),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: withHaptic(
                        pairing || library.busy ? null : _scanQr,
                      ),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: const Text('Сканировать QR-код'),
                    ),
                    OutlinedButton.icon(
                      onPressed: withHaptic(
                        pairing || library.busy ? null : _enterCode,
                      ),
                      icon: const Icon(Icons.pin_outlined),
                      label: const Text('Подключить по коду'),
                    ),
                    OutlinedButton.icon(
                      onPressed: withHaptic(
                        pairing || library.busy
                            ? null
                            : () => openLettHubPage(context, library),
                      ),
                      icon: const Icon(Icons.hub_outlined),
                      label: const Text('Войти через LettID'),
                    ),
                  ],
                ),
                const SizedBox(height: 13),
                TextField(
                  controller: address,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Адрес моста',
                    hintText: 'http://192.168.1.20:4535',
                  ),
                ),
                const SizedBox(height: 9),
                TextField(
                  controller: remoteAddress,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Удалённый адрес (необязательно)',
                  ),
                ),
                const SizedBox(height: 9),
                TextField(
                  controller: key,
                  obscureText: hidden,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Ключ моста',
                    suffixIcon: IconButton(
                      tooltip: hidden ? 'Показать ключ' : 'Скрыть ключ',
                      onPressed: withHaptic(
                        () => setState(() => hidden = !hidden),
                      ),
                      icon: Icon(
                        hidden
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                PressScale(
                  child: FilledButton.icon(
                    onPressed: withHaptic(
                      library.busy || pairing
                          ? null
                          : () async {
                              setState(() => formError = null);
                              try {
                                await library.configure(
                                  address.text,
                                  key.text,
                                  remoteAddress: remoteAddress.text,
                                );
                                if (context.mounted &&
                                    library.syncError == null) {
                                  showTopToast(context, 'Синхронизировано.');
                                }
                              } on FormatException catch (error) {
                                if (mounted) {
                                  setState(() => formError = error.message);
                                }
                              }
                            },
                    ),
                    icon: const Icon(Icons.sync_rounded),
                    label: Text(
                      library.connected ? 'Синхронизировать' : 'Подключить',
                    ),
                  ),
                ),
                if (library.busy || pairing) ...[
                  const SizedBox(height: 10),
                  const LinearProgressIndicator(),
                ],
                if ((formError ?? library.syncError) case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(error, style: TextStyle(color: lt.error)),
                  ),
                if (library.lastSync case final date?)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'Синхронизировано · ${formatDate(date)}',
                      style: TextStyle(color: lt.dim),
                    ),
                  ),
                if (library.connected && !pairing) ...[
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: withHaptic(() {
                      unawaited(library.disconnect());
                      key.clear();
                      address.clear();
                      remoteAddress.clear();
                      showTopToast(context, 'Мост отключён.');
                    }),
                    child: const Text('Отключить мост'),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );
}

Future<void> enableAlerts() async {
  try {
    await device.invokeMethod<void>('enableAlerts');
  } on MissingPluginException {
    /* The widget test host has no device. */
  }
}

String formatDate(DateTime value) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(value.day)}.${two(value.month)}  ${two(value.hour)}:${two(value.minute)}';
}

class TaskEditor extends StatefulWidget {
  const TaskEditor({required this.task, super.key});
  final Fields? task;

  @override
  State<TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<TaskEditor> {
  late final name = TextEditingController(
    text: widget.task?['Name'] as String?,
  );
  late DateTime? due = (widget.task?['Due'] as int? ?? 0) == 0
      ? null
      : fromTicks(widget.task!['Due'] as int);
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Widget _presetChip(BuildContext context, String label, VoidCallback onTap) {
    final lt = context.lt;
    return PressScale(
      child: Material(
        color: lt.raised,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: withHaptic(onTap),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            child: Text(
              label,
              style: TextStyle(
                color: lt.ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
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
    return Padding(
      padding: EdgeInsets.fromLTRB(
        19,
        14,
        19,
        18 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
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
              widget.task == null ? 'Новое дело' : 'Изменить дело',
              style: TextStyle(
                color: lt.ink,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              maxLength: 256,
              decoration: InputDecoration(
                labelText: 'Название',
                fillColor: lt.raised,
              ),
            ),
            const SizedBox(height: 6),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.notifications_outlined,
                color: due != null ? lt.accent : lt.dim,
              ),
              title: Text(
                due == null ? 'Назначить напоминание' : formatDate(due!),
                style: TextStyle(color: lt.ink, fontWeight: FontWeight.w600),
              ),
              onTap: withHaptic(_pickDate),
              trailing: due == null
                  ? null
                  : IconButton(
                      tooltip: 'Очистить напоминание',
                      onPressed: withHaptic(() => setState(() => due = null)),
                      icon: Icon(Icons.close_rounded, color: lt.dim),
                    ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _presetChip(
                  context,
                  'Через час',
                  () => setState(
                    () => due = DateTime.now().add(const Duration(hours: 1)),
                  ),
                ),
                _presetChip(context, 'Завтра в 09:00', () {
                  final now = DateTime.now();
                  setState(
                    () => due = DateTime(now.year, now.month, now.day + 1, 9),
                  );
                }),
                _presetChip(
                  context,
                  'Без напоминания',
                  () => setState(() => due = null),
                ),
              ],
            ),
            if (error case final err?) ...[
              const SizedBox(height: 8),
              Text(err, style: TextStyle(color: lt.error)),
            ],
            const SizedBox(height: 14),
            PressScale(
              child: FilledButton(
                onPressed: withHaptic(() {
                  if (name.text.trim().isEmpty) {
                    setState(() => error = 'Введи название дела.');
                    return;
                  }
                  Navigator.pop(context, <String, dynamic>{
                    'Id': widget.task?['Id'] ?? id(),
                    'Name': name.text.trim(),
                    'Done': widget.task?['Done'] ?? false,
                    'Due': due == null ? 0 : ticks(due!),
                    'FocusMinutes': widget.task?['FocusMinutes'] ?? 25,
                  });
                }),
                child: const Text('Сохранить'),
              ),
            ),
            if (widget.task != null)
              TextButton(
                onPressed: withHaptic(
                  () => Navigator.pop(context, <String, dynamic>{
                    'removed': true,
                  }),
                ),
                child: Text('Удалить дело', style: TextStyle(color: lt.error)),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = DateTime(now.year - 1);
    final last = DateTime(now.year + 10);
    final selected = due ?? now;
    final initial = selected.isBefore(first) || selected.isAfter(last)
        ? now
        : selected;
    final day = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    setState(
      () =>
          due = DateTime(day.year, day.month, day.day, time.hour, time.minute),
    );
  }
}
