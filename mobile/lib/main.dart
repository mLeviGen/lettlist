import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge_qr.dart';
import 'catalog.dart' show CatalogPage, catalogPageLabel;
import 'desktop_shell.dart';
import 'haptics.dart';
import 'letthub_sheet.dart';
import 'library.dart';
import 'local_images.dart';
import 'poster_cache.dart';
import 'queue_summary.dart';
import 'shikimori.dart';
import 'themes.dart';
import 'ui_parts.dart';
import 'updates.dart';

// Kept exported for catalog.dart compatibility; main.dart uses context.lt.* everywhere.
const dim = Color(0xffacabb5);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final path = await device.invokeMethod<String>('storage');
    if (path == null) throw StateError(tr('Нет папки данных.'));
    if (isDesktopHost) {
      PaintingBinding.instance.imageCache.maximumSize = 240;
      PaintingBinding.instance.imageCache.maximumSizeBytes = 20 << 20;
    }
    PosterCache.configure(Directory('$path/posters'));
    LocalImageStore.configure(Directory(path));
    final library = MobileLibrary(File('$path/library.json'));
    await library.load();
    // Обновления «по воздуху», как в Lettudio: перед перезапуском дописать библиотеку на диск.
    unawaited(
      updater.start(storage: path, beforeRestart: library.flush).catchError((
        Object _,
      ) {}),
    );
    runApp(LettListApp(library: library));
  } catch (_) {
    runApp(
      MaterialApp(
        theme: buildLettThemeData(themeById(null)),
        home: Scaffold(
          body: SafeArea(
            child: Center(child: Text(tr('Не удалось открыть список LettList.'))),
          ),
        ),
      ),
    );
  }
}

/// Высота кнопок и поиска в шапке очереди на ПК — как у стандартной
/// FilledButton («Добавить дело»): 40 с поправкой на плотность (на ПК 32).
double queueHeaderControlHeight(BuildContext context) =>
    40 + Theme.of(context).visualDensity.baseSizeAdjustment.dy;

class LettListApp extends StatelessWidget {
  const LettListApp({
    required this.library,
    this.forceDesktop,
    super.key,
  });
  final MobileLibrary library;
  final bool? forceDesktop;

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
          locale: library.effectiveLocale,
          supportedLocales: const [Locale('ru'), Locale('uk'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: LibraryScreen(library: library, forceDesktop: forceDesktop),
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
  const LibraryScreen({
    required this.library,
    this.forceDesktop,
    super.key,
  });
  final MobileLibrary library;
  final bool? forceDesktop;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

enum _StatsPeriod {
  week('7 дней'),
  month('Месяц'),
  year('Год'),
  all('За всё время');

  const _StatsPeriod(this.label);
  final String label;
}

class _LibraryScreenState extends State<LibraryScreen>
    with WidgetsBindingObserver {
  int tab = 0;
  _StatsPeriod _statsPeriod = _StatsPeriod.week;
  bool _chartWatchMinutes = false;
  String section = 'Тайтлы';
  String? collection;
  String filter = 'all';
  String query = '';
  bool showCollections = false;
  String _doneSort = 'default';
  String _doneLengthFilter = 'all';
  final Set<String> expandedCollections = {};
  final Map<String, int> _collectionVisibleLimits = {};
  final Set<String> _expandedTasks = {};
  final Set<String> _collapsedSubtasks = {};
  String? _selectedTitleId;
  String? _addingSubtaskTaskId;
  String? _addingParentSubtaskId;
  String? expandedContinueTitleId;
  int _shownHubExpiry = 0;
  late final TextEditingController _searchController = TextEditingController();
  late final TextEditingController _subtaskController = TextEditingController();
  MobileLibrary get library => widget.library;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    library.addListener(_onHubSessionChanged);
    library.start();
    if (!_underTest) {
      _animeRefresh = Timer(const Duration(seconds: 8), () {
        unawaited(refreshShikimoriTitles(library));
      });
    }
  }

  Timer? _animeRefresh;
  static final _underTest = Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    library.active(state == AppLifecycleState.resumed);
    // Вернулись (в том числе из «разрешить установку») — продолжить обновление или проверить.
    if (state == AppLifecycleState.resumed) {
      updater.onResume();
      if (!_underTest) unawaited(refreshShikimoriTitles(library));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    library.removeListener(_onHubSessionChanged);
    _animeRefresh?.cancel();
    _searchController.dispose();
    _subtaskController.dispose();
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
      final useDesktop =
          widget.forceDesktop ??
          (isDesktopHost &&
              !Platform.environment.containsKey('FLUTTER_TEST') &&
              MediaQuery.sizeOf(context).width >= 560);
      if (useDesktop) {
        return DesktopShell(
          library: library,
          selectedTab: tab,
          onSelectTab: (value) => setState(() => tab = value),
          queueBuilder: _queue,
          tasksBuilder: _tasks,
          statsBuilder: _stats,
          onOpenBridge: _openBridge,
          bottomDockBuilder: (dockCtx) {
            if (section != 'Тайтлы') return null;
            final featured = _featuredWatchingTitle();
            if (featured == null) return null;
            return _FloatingContinueCard(
              key: ValueKey('continue-${featured['Id']}'),
              library: library,
              title: featured,
              desktop: true,
              expanded: expandedContinueTitleId == featured['Id'],
              onToggleExpanded: () => setState(() {
                final id = featured['Id'] as String;
                expandedContinueTitleId = expandedContinueTitleId == id
                    ? null
                    : id;
              }),
              onContinue: () => _detail(dockCtx, featured),
            );
          },
          onQuickAdd: (navCtx) =>
              tab == 1 ? _editTask(navCtx) : _addTitle(navCtx),
          nativeWindowControls:
              !Platform.environment.containsKey('FLUTTER_TEST'),
        );
      }

      final lt = context.lt;
      final error = library.storageError;
      return Scaffold(
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (error != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    kPageGutter,
                    6 + MediaQuery.paddingOf(context).top,
                    kPageGutter,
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
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
                child: UpdateBanner(
                  onOpen: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const UpdatesPage()),
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: LettListTabs(
          selectedIndex: tab,
          onSelected: (value) => setState(() => tab = value),
        ),
      );
    },
  );

  static int _statusOrder(String status) => switch (status) {
    'watching' => 0,
    'planned' => 1,
    _ => 2,
  };

  Map<String, int> _lastOpenedById() {
    final lastOpened = <String, int>{};
    for (final event in library.history) {
      final id = event['TitleId'] as String?;
      final at = event['At'] as int? ?? 0;
      if (id != null && at > (lastOpened[id] ?? 0)) {
        lastOpened[id] = at;
      }
    }
    return lastOpened;
  }

  Fields? _featuredWatchingTitle() {
    final lastOpened = _lastOpenedById();
    final watching =
        library.titles
            .where(
              (title) =>
                  category(title) == 'Тайтлы' &&
                  library.status(title['Id'] as String) == 'watching',
            )
            .toList()
          ..sort(
            (a, b) =>
                (lastOpened[b['Id']] ?? 0).compareTo(lastOpened[a['Id']] ?? 0),
          );
    return watching.isNotEmpty ? watching.first : null;
  }

  Widget _queue(BuildContext context) {
    final lt = context.lt;
    final titles = library.titles;
    final videos = titles
        .where((title) => category(title) == 'Тайтлы')
        .toList();
    bool hasStatus(Fields title, String value) =>
        library.status(title['Id'] as String) == value;

    final lastOpened = _lastOpenedById();

    final watching =
        videos.where((title) => hasStatus(title, 'watching')).toList()..sort(
          (a, b) =>
              (lastOpened[b['Id']] ?? 0).compareTo(lastOpened[a['Id']] ?? 0),
        );

    final titleOrder = library.titleOrderFor(section);
    final titleRank = {
      for (var i = 0; i < titleOrder.length; i++) titleOrder[i]: i,
    };
    final collectionOrder = library.collectionOrderFor(section);
    final collectionRank = {
      for (var i = 0; i < collectionOrder.length; i++) collectionOrder[i]: i,
    };

    final inSection = titles
        .where((title) => category(title) == section)
        .toList();
    final collections =
        inSection
            .map((title) => (title['Collection'] as String? ?? '').trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList()
          ..sort((a, b) {
            final rA = collectionRank[a];
            final rB = collectionRank[b];
            if (rA != null || rB != null) {
              return (rA ?? 1 << 20).compareTo(rB ?? 1 << 20);
            }
            return a.toLowerCase().compareTo(b.toLowerCase());
          });
    final hasUngrouped = inSection.any(
      (title) => (title['Collection'] as String? ?? '').trim().isEmpty,
    );
    final selectedGroup =
        (collection == kNoCollectionFilter && hasUngrouped) ||
            collections.contains(collection)
        ? collection
        : null;
    final term = query.trim().toLowerCase();
    final isDoneView =
        section == 'Тайтлы' &&
        (filter == 'done' || selectedGroup?.toLowerCase() == 'просмотренное');

    final retroStats = <String, ({int episodes, int minutes})>{};
    if (isDoneView &&
        (_doneLengthFilter != 'all' ||
            _doneSort == 'length_desc' ||
            _doneSort == 'length_asc')) {
      for (final event in library.history) {
        if (event['Action'] != 'time') continue;
        final tid = event['TitleId'] as String?;
        if (tid == null) continue;
        final evEps = (event['Episodes'] as num?)?.toInt() ?? 0;
        final evMins = (event['Minutes'] as num?)?.toInt() ?? 0;
        final prev = retroStats[tid];
        if (prev == null || evEps > prev.episodes || evMins > prev.minutes) {
          retroStats[tid] = (episodes: evEps, minutes: evMins);
        }
      }
    }

    ({int episodes, int minutes}) lengthStatsFor(Fields item) {
      final eps = library.episodes(item);
      if (eps.isNotEmpty) {
        var mins = 0;
        for (final ep in eps) {
          mins += (ep['Minutes'] as num?)?.toInt() ?? 0;
        }
        return (episodes: eps.length, minutes: mins);
      }
      final tid = item['Id'] as String?;
      return (tid != null ? retroStats[tid] : null) ??
          (episodes: 0, minutes: 0);
    }

    final shown =
        inSection.where((title) {
          final col = (title['Collection'] as String? ?? '').trim();
          final matchesGroup =
              showCollections ||
              selectedGroup == null ||
              (selectedGroup == kNoCollectionFilter
                  ? col.isEmpty
                  : col == selectedGroup);
          final matchesStatus = filter == 'all' || hasStatus(title, filter);
          final haystack =
              '${title['Name'] ?? ''} ${title['SourceUrl'] ?? ''} ${showCollections ? col : ''}'
                  .toLowerCase();
          if (!matchesGroup || !matchesStatus || !haystack.contains(term)) {
            return false;
          }
          if (isDoneView && _doneLengthFilter != 'all') {
            final epCount = lengthStatsFor(title).episodes;
            final matchesLength = switch (_doneLengthFilter) {
              'movie' => title['Kind'] == 'Фильм' || epCount == 1,
              'short' => epCount >= 2 && epCount <= 13,
              'medium' => epCount >= 14 && epCount <= 26,
              'long' => epCount >= 27,
              _ => true,
            };
            if (!matchesLength) return false;
          }
          return true;
        }).toList()..sort((a, b) {
          final idA = a['Id'] as String;
          final idB = b['Id'] as String;
          final stA = library.status(idA);
          final stB = library.status(idB);
          // Status priority ALWAYS wins first so "Смотрю" stays pinned at top
          // even after drag reordering inside a status section.
          final byStatus = _statusOrder(stA).compareTo(_statusOrder(stB));
          if (byStatus != 0) return byStatus;

          int byName() => (a['Name'] as String? ?? '').toLowerCase().compareTo(
            (b['Name'] as String? ?? '').toLowerCase(),
          );

          if (isDoneView && _doneSort != 'default') {
            switch (_doneSort) {
              case 'date_desc':
              case 'date_asc':
                final da = parseWatchedDate(a['WatchedDate'] as String?);
                final db = parseWatchedDate(b['WatchedDate'] as String?);
                if (da == null && db == null) return byName();
                if (da == null) return 1;
                if (db == null) return -1;
                final cmp = _doneSort == 'date_desc'
                    ? db.compareTo(da)
                    : da.compareTo(db);
                return cmp != 0 ? cmp : byName();
              case 'rating_desc':
              case 'rating_asc':
                final ra = library.titleRating(a);
                final rb = library.titleRating(b);
                if (ra == null && rb == null) return byName();
                if (ra == null) return 1;
                if (rb == null) return -1;
                final cmp = _doneSort == 'rating_desc'
                    ? rb.compareTo(ra)
                    : ra.compareTo(rb);
                return cmp != 0 ? cmp : byName();
              case 'length_desc':
              case 'length_asc':
                final sa = lengthStatsFor(a);
                final sb = lengthStatsFor(b);
                if (sa.episodes <= 0 && sb.episodes <= 0) return byName();
                if (sa.episodes <= 0) return 1;
                if (sb.episodes <= 0) return -1;
                final cmpEp = _doneSort == 'length_desc'
                    ? sb.episodes.compareTo(sa.episodes)
                    : sa.episodes.compareTo(sb.episodes);
                if (cmpEp != 0) return cmpEp;
                final cmpMin = _doneSort == 'length_desc'
                    ? sb.minutes.compareTo(sa.minutes)
                    : sa.minutes.compareTo(sb.minutes);
                return cmpMin != 0 ? cmpMin : byName();
            }
          }

          final rA = titleRank[idA];
          final rB = titleRank[idB];
          if (rA != null || rB != null) {
            final byRank = (rA ?? 1 << 20).compareTo(rB ?? 1 << 20);
            if (byRank != 0) return byRank;
          }
          if (stA == 'watching') {
            return (lastOpened[idB] ?? 0).compareTo(lastOpened[idA] ?? 0);
          }
          return byName();
        });

    final visibleIds = [for (final item in shown) item['Id'] as String];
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
          final rA = collectionRank[a];
          final rB = collectionRank[b];
          if (rA != null || rB != null) {
            final byRank = (rA ?? 1 << 20).compareTo(rB ?? 1 << 20);
            if (byRank != 0) return byRank;
          }
          if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
          return a.toLowerCase().compareTo(b.toLowerCase());
        });
      for (final key in keys) {
        grouped.add(MapEntry(key, buckets[key]!));
      }
    }
    final visibleFolders = [for (final entry in grouped) entry.key];

    final desktop = DesktopScope.isDesktop(context);
    final sectionTitle = switch (section) {
      'Чтение' => tr('Чтение'),
      'Ссылки' => tr('Сохранённые ссылки'),
      _ => '',
    };

    const doneSortLabels = <String, String>{
      'default': 'По порядку',
      'date_desc': 'Дата (новые)',
      'date_asc': 'Дата (старые)',
      'rating_desc': 'Оценка (высокие)',
      'rating_asc': 'Оценка (низкие)',
      'length_desc': 'Длиннее (серии)',
      'length_asc': 'Короче (серии)',
    };
    const doneLengthLabels = <String, String>{
      'all': 'Любая длит.',
      'movie': 'Фильм (1 эп.)',
      'short': 'До 13 серий',
      'medium': '14–26 серий',
      'long': '27+ серий',
    };

    Widget buildSearchField() {
      if (!desktop) {
        return TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => query = value),
          decoration: InputDecoration(
            hintText: tr('Название или ссылка'),
            prefixIcon: Icon(Icons.search_rounded, color: lt.dim),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: tr('Очистить поиск'),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => query = '');
                    },
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: lt.dim,
                    ),
                  ),
          ),
        );
      }
      return SizedBox(
        width: 240,
        height: queueHeaderControlHeight(context),
        child: TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => query = value),
          expands: true,
          maxLines: null,
          textAlignVertical: TextAlignVertical.center,
          style: TextStyle(color: lt.ink, fontSize: 13),
          decoration: InputDecoration(
            hintText: tr('Найти в списке'),
            hintStyle: TextStyle(color: lt.quiet, fontSize: 13),
            isDense: true,
            filled: true,
            fillColor: lt.surface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 6,
            ),
            prefixIcon: Icon(Icons.search_rounded, size: 16, color: lt.quiet),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 34,
              minHeight: 28,
            ),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: tr('Очистить поиск'),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => query = '');
                    },
                    icon: Icon(Icons.close_rounded, size: 15, color: lt.dim),
                  ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide(color: lt.edge),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide(color: lt.edge),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide(color: lt.accent),
            ),
          ),
        ),
      );
    }

    Widget desktopCollectionsGrid() => SliverToBoxAdapter(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cols = constraints.maxWidth >= 1060
              ? 3
              : (constraints.maxWidth >= 680 ? 2 : 1);
          if (cols == 1) {
            return Column(
              children: [
                for (final group in grouped)
                  _collectionCard(
                    context,
                    group.key,
                    group.value,
                    forceExpanded: term.isNotEmpty,
                    visibleFolders: visibleFolders,
                    visibleIds: visibleIds,
                  ),
              ],
            );
          }
          final buckets = List.generate(
            cols,
            (_) => <MapEntry<String, List<Fields>>>[],
          );
          for (var i = 0; i < grouped.length; i++) {
            buckets[i % cols].add(grouped[i]);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var col = 0; col < cols; col++) ...[
                if (col > 0) const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    children: [
                      for (final group in buckets[col])
                        _collectionCard(
                          context,
                          group.key,
                          group.value,
                          forceExpanded: term.isNotEmpty,
                          visibleFolders: visibleFolders,
                          visibleIds: visibleIds,
                        ),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );

    final continueCard = desktop || featured == null
        ? null
        : _FloatingContinueCard(
            key: ValueKey('continue-${featured['Id']}'),
            library: library,
            title: featured,
            desktop: false,
            expanded: expandedContinueTitleId == featured['Id'],
            onToggleExpanded: () => setState(() {
              final id = featured['Id'] as String;
              expandedContinueTitleId = expandedContinueTitleId == id
                  ? null
                  : id;
            }),
            onContinue: () => _detail(context, featured),
          );

    final filterControls = <Widget>[
      _modeChip(
        context,
        label: tr('Все'),
        selected: !showCollections,
        onTap: () => setState(() => showCollections = false),
      ),
      _modeChip(
        context,
        label: tr('Подборки'),
        selected: showCollections,
        onTap: () => setState(() => showCollections = true),
      ),
      LettFrostedDropdown<String>(
        label: tr('Раздел'),
        selectedValue: section,
        selectedLabel: tr(section),
        options: [
          for (final name in const ['Тайтлы', 'Чтение', 'Ссылки'])
            LettDropdownOption(value: name, label: tr(name)),
        ],
        onSelected: (value) => setState(() {
          section = value;
          filter = 'all';
          collection = null;
          if (value != 'Тайтлы') {
            _doneSort = 'default';
            _doneLengthFilter = 'all';
          }
        }),
      ),
      if (!showCollections && collections.isNotEmpty)
        LettFrostedDropdown<String>(
          label: tr('Подборка'),
          selectedValue: selectedGroup ?? '',
          selectedLabel: selectedGroup == kNoCollectionFilter
              ? tr('Без подборки')
              : selectedGroup ?? tr('Все подборки'),
          options: [
            LettDropdownOption(value: '', label: tr('Все подборки')),
            if (hasUngrouped)
              LettDropdownOption(
                value: kNoCollectionFilter,
                label: tr('Без подборки'),
              ),
            for (final group in collections)
              LettDropdownOption(value: group, label: group),
          ],
          onSelected: (value) =>
              setState(() => collection = value.isEmpty ? null : value),
        ),
      if (desktop && section == 'Тайтлы')
        LettFrostedDropdown<String>(
          label: tr('Статус'),
          selectedValue: filter,
          selectedLabel: filter == 'all'
              ? tr('Все статусы')
              : tr(statuses[filter] ?? 'Все статусы'),
          options: [
            LettDropdownOption(value: 'all', label: tr('Все статусы')),
            for (final entry in statuses.entries)
              LettDropdownOption(value: entry.key, label: tr(entry.value)),
          ],
          onSelected: (value) => setState(() => filter = value),
        ),
      if (isDoneView) ...[
        LettFrostedDropdown<String>(
          label: tr('Сортировка'),
          selectedValue: _doneSort,
          selectedLabel: tr(doneSortLabels[_doneSort] ?? 'По порядку'),
          options: [
            for (final entry in doneSortLabels.entries)
              LettDropdownOption(value: entry.key, label: tr(entry.value)),
          ],
          onSelected: (value) => setState(() => _doneSort = value),
        ),
        LettFrostedDropdown<String>(
          label: tr('Длительность'),
          selectedValue: _doneLengthFilter,
          selectedLabel: tr(
            doneLengthLabels[_doneLengthFilter] ?? 'Любая длит.',
          ),
          options: [
            for (final entry in doneLengthLabels.entries)
              LettDropdownOption(value: entry.key, label: tr(entry.value)),
          ],
          onSelected: (value) => setState(() => _doneLengthFilter = value),
        ),
      ],
    ];
    final statusEntries = {'all': 'Все статусы', ...statuses}.entries.toList();

    Widget buildBody(double topPad) => Stack(
      children: [
        RefreshIndicator(
          edgeOffset: topPad,
          onRefresh: () {
            LettHaptics.tap();
            return _syncQueueWithWatchTime(context);
          },
          child: CustomScrollView(
            scrollCacheExtent: const ScrollCacheExtent.pixels(800),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: desktop
                      ? const EdgeInsets.fromLTRB(16, 6, 24, 8)
                      : EdgeInsets.fromLTRB(0, 6 + topPad, 0, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (desktop)
                        LayoutBuilder(
                          builder: (headerCtx, constraints) {
                            final compact = constraints.maxWidth < 760;
                            final sectionHeading = sectionTitle.isEmpty
                                ? null
                                : Text(
                                    sectionTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: lt.ink,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  );
                            final filters = Wrap(
                              alignment: WrapAlignment.start,
                              spacing: 7,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: filterControls,
                            );
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        tr('Очередь просмотра'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: lt.ink,
                                          fontSize: compact ? 23 : 27,
                                          height: 1.12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    SizedBox(
                                      width: compact ? 180 : 240,
                                      child: buildSearchField(),
                                    ),
                                    const SizedBox(width: 8),
                                    PressScale(
                                      child: compact
                                          ? IconButton.filled(
                                              tooltip: tr('Добавить тайтл'),
                                              style: IconButton.styleFrom(
                                                fixedSize: Size.square(
                                                  queueHeaderControlHeight(
                                                    context,
                                                  ),
                                                ),
                                                minimumSize: Size.square(
                                                  queueHeaderControlHeight(
                                                    context,
                                                  ),
                                                ),
                                                padding: EdgeInsets.zero,
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                              onPressed: () =>
                                                  _addTitle(context),
                                              icon: const Icon(
                                                Icons.add_rounded,
                                              ),
                                            )
                                          : FilledButton.icon(
                                              // Высота по умолчанию — как у
                                              // «Добавить дело».
                                              style: FilledButton.styleFrom(
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                              onPressed: () =>
                                                  _addTitle(context),
                                              icon: const Icon(
                                                Icons.add_rounded,
                                                size: 18,
                                              ),
                                              label: Text(tr('Добавить тайтл')),
                                            ),
                                    ),
                                    const SizedBox(width: 8),
                                    Builder(
                                      builder: (moreCtx) => PressScale(
                                        child: IconButton(
                                          tooltip: tr('Дополнительно'),
                                          style: IconButton.styleFrom(
                                            fixedSize: Size.square(
                                              queueHeaderControlHeight(
                                                context,
                                              ),
                                            ),
                                            minimumSize: Size.square(
                                              queueHeaderControlHeight(
                                                context,
                                              ),
                                            ),
                                            padding: EdgeInsets.zero,
                                            tapTargetSize:
                                                MaterialTapTargetSize
                                                    .shrinkWrap,
                                            backgroundColor: lt.surface,
                                            foregroundColor: lt.ink,
                                            side: BorderSide(color: lt.edge),
                                          ),
                                          onPressed: () {
                                            final box =
                                                moreCtx.findRenderObject()
                                                    as RenderBox?;
                                            final anchor = box != null
                                                ? box.localToGlobal(
                                                    Offset(
                                                      0,
                                                      box.size.height + 6,
                                                    ),
                                                  )
                                                : Offset.zero;
                                            unawaited(
                                              _showQueueMoreMenu(
                                                context,
                                                anchor,
                                              ),
                                            );
                                          },
                                          icon: const Icon(
                                            Icons.more_horiz_rounded,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                QueueSummaryBar(
                                  library: library,
                                  onOpenTitle: _detail,
                                ),
                                const SizedBox(height: 12),
                                filters,
                                if (sectionHeading != null) ...[
                                  const SizedBox(height: 12),
                                  sectionHeading,
                                ],
                              ],
                            );
                          },
                        )
                      else
                        QueueSummaryBar(
                          library: library,
                          onOpenTitle: _detail,
                          scrollPadding: const EdgeInsets.symmetric(
                            horizontal: kPageGutter,
                          ),
                        ),
                      if (!desktop) ...[
                        const SizedBox(height: 10),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: kPageGutter,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < filterControls.length; i++) ...[
                                if (i > 0) const SizedBox(width: 7),
                                filterControls[i],
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (!desktop && section == 'Тайтлы') ...[
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: kPageGutter,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < statusEntries.length; i++) ...[
                                if (i > 0) const SizedBox(width: 6),
                                _statusFilterChip(
                                  context,
                                  label: tr(statusEntries[i].value),
                                  selected: filter == statusEntries[i].key,
                                  onTap: () => setState(
                                    () => filter = statusEntries[i].key,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (titles.isEmpty) ...[
                        const SizedBox(height: 16),
                        if (desktop)
                          Card(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                              side: BorderSide(color: lt.edge),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr('Очередь пока пуста'),
                                    style: TextStyle(
                                      color: lt.ink,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    tr('Войдите в LettID для синхронизации или добавьте первый тайтл.'),
                                    style: TextStyle(
                                      color: lt.dim,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    children: [
                                      if (!library.hubConnected)
                                        PressScale(
                                          child: FilledButton.icon(
                                            onPressed: () =>
                                                DesktopScope.maybeOf(
                                                  context,
                                                )?.onOpenSignIn?.call(),
                                            icon: const Icon(
                                              Icons.person_outline_rounded,
                                              size: 18,
                                            ),
                                            label: Text(
                                              tr('Войти через LettID'),
                                            ),
                                          ),
                                        ),
                                      PressScale(
                                        child: OutlinedButton.icon(
                                          onPressed: () => _addTitle(context),
                                          icon: const Icon(
                                            Icons.add_rounded,
                                            size: 18,
                                          ),
                                          label: Text(tr('Добавить тайтл')),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: kPageGutter,
                            ),
                            child: Card(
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
                                      tr('Перенеси свою очередь с компьютера'),
                                      style: TextStyle(
                                        color: lt.ink,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      tr('Укажи адрес и ключ моста или добавь первый тайтл.'),
                                      style: TextStyle(color: lt.dim),
                                    ),
                                    const SizedBox(height: 11),
                                    PressScale(
                                      child: FilledButton.tonalIcon(
                                        onPressed: _openBridge,
                                        icon: const Icon(Icons.cloud_outlined),
                                        label: Text(tr('Подключить мост')),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ] else if (shown.isEmpty)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal:
                                (desktop ? 0 : kPageGutter) + kTextInset,
                            vertical: 8,
                          ),
                          child: Text(
                            term.isNotEmpty
                                ? tr('Ничего не найдено.')
                                : tr('В этом списке пока пусто.'),
                            style: TextStyle(color: lt.dim, fontSize: 12.5),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (shown.isNotEmpty)
                SliverPadding(
                  padding: desktop
                      ? EdgeInsets.fromLTRB(
                          16,
                          2,
                          24,
                          featured != null ? 108 : 24,
                        )
                      : EdgeInsets.fromLTRB(
                          kPageGutter,
                          2,
                          kPageGutter,
                          featured != null ? 108 : 20,
                        ),
                  sliver: showCollections
                      ? (desktop
                            ? desktopCollectionsGrid()
                            : SliverList.builder(
                                itemCount: grouped.length,
                                itemBuilder: (context, index) {
                                  final group = grouped[index];
                                  return _collectionCard(
                                    context,
                                    group.key,
                                    group.value,
                                    forceExpanded: term.isNotEmpty,
                                    visibleFolders: visibleFolders,
                                    visibleIds: visibleIds,
                                  );
                                },
                              ))
                      : SliverList.builder(
                          itemCount: shown.length,
                          itemBuilder: (context, index) => _titleRow(
                            context,
                            shown[index],
                            insideFolder: false,
                            visibleIds: visibleIds,
                          ),
                        ),
                ),
            ],
          ),
        ),
        if (continueCard != null)
          Positioned(
            left: kPageGutter,
            right: kPageGutter,
            bottom: 10,
            child: continueCard,
          ),
      ],
    );

    if (desktop) return buildBody(0);

    return ScrolledHeaderColumn(
      key: const ValueKey('mobile-tab-queue'),
      header: (scrolled) => LettSubpageHeader(
        title: tr('Очередь просмотра'),
        scrolled: scrolled,
        back: false,
        actions: [
          PressScale(
            child: IconButton(
              tooltip: tr('Добавить просмотренный'),
              color: lt.ink,
              onPressed: () =>
                  unawaited(showAddWatchedTitleSheet(context, library)),
              icon: const Icon(Icons.check_circle_outline_rounded),
            ),
          ),
          PressScale(
            child: IconButton(
              tooltip: tr('Добавить тайтл'),
              color: lt.ink,
              onPressed: () => _addTitle(context),
              icon: const Icon(Icons.add_rounded),
            ),
          ),
        ],
      ),
      body: Builder(
        builder: (scrollContext) {
          final headerTop = HeaderInset.of(scrollContext);
          return buildBody(headerTop);
        },
      ),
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
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            LettHaptics.tap();
            onTap();
          },
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: kFilterControlHeight,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: selected ? lt.accent : lt.edge),
            ),
            child: Center(
              widthFactor: 1,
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
          onTap: () {
            LettHaptics.tap();
            onTap();
          },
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
    List<String> visibleFolders = const [],
    List<String> visibleIds = const [],
  }) {
    final lt = context.lt;
    final desktop = DesktopScope.isDesktop(context);
    final key = '$section::$folderName';
    final isExpanded = forceExpanded || expandedCollections.contains(key);
    final unnamed = folderName.isEmpty;

    Widget buildCard({bool dropHighlight = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _CollectionCardShell(
        surfaceColor: lt.surface,
        borderColor: dropHighlight ? lt.accent : lt.edge,
        borderWidth: dropHighlight ? 1.8 : 1,
        header: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapUp: desktop
              ? (d) => _showCollectionContextMenu(
                  context,
                  folderName,
                  d.globalPosition,
                )
              : null,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              hoverColor: lt.hover,
              onTap: () => setState(() {
                if (expandedCollections.contains(key)) {
                  expandedCollections.remove(key);
                } else {
                  expandedCollections.add(key);
                }
              }),
              onLongPress: desktop
                  ? null
                  : () => showCollectionActionsSheet(
                      context,
                      library,
                      folderName,
                      section,
                    ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 22,
                      child: Center(
                        child: Icon(
                          isExpanded
                              ? Icons.folder_open_rounded
                              : Icons.folder_outlined,
                          size: 20,
                          color: unnamed ? lt.dim : lt.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        unnamed ? tr('Без подборки') : folderName,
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
                      tooltip: tr('Действия с подборкой'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => showCollectionActionsSheet(
                        context,
                        library,
                        folderName,
                        section,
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
        ),
        expandedBody: isExpanded
            ? () {
                final limit = _collectionVisibleLimits[key] ?? 30;
                final visibleItems = items.length > limit
                    ? items.take(limit).toList()
                    : items;
                final remaining = items.length - visibleItems.length;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Divider(color: lt.edge, height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                      child: Column(
                        children: [
                          for (final item in visibleItems)
                            _titleRow(
                              context,
                              item,
                              insideFolder: true,
                              visibleIds: visibleIds,
                            ),
                          if (remaining > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: SizedBox(
                                width: double.infinity,
                                child: TextButton(
                                  onPressed: () => setState(() {
                                    _collectionVisibleLimits[key] = limit + 30;
                                  }),
                                  child: Text(
                                    trShowMoreCount(
                                      math.min(30, remaining),
                                      remaining,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              }()
            : null,
      ),
    );

    if (!desktop) return buildCard();

    return DragTarget<String>(
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        if (data.startsWith('folder:')) {
          return data.substring(7) != folderName;
        }
        if (data.startsWith('title:')) {
          return true;
        }
        return false;
      },
      onAcceptWithDetails: (details) {
        final data = details.data;
        if (data.startsWith('folder:')) {
          library.reorderCollection(
            section,
            visibleFolders,
            data.substring(7),
            folderName,
          );
        } else if (data.startsWith('title:')) {
          library.moveTitleToCollection(data.substring(6), folderName);
        }
      },
      builder: (context, candidates, _) {
        final card = buildCard(dropHighlight: candidates.isNotEmpty);
        if (unnamed) return card;
        return Draggable<String>(
          data: 'folder:$folderName',
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: Material(
            type: MaterialType.transparency,
            child: FrostedSurface(
              radius: 14,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.folder_outlined, size: 18, color: lt.accent),
                    const SizedBox(width: 8),
                    Text(
                      folderName,
                      style: TextStyle(
                        color: lt.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.38, child: card),
          child: card,
        );
      },
    );
  }

  Widget _titleRow(
    BuildContext context,
    Fields title, {
    required bool insideFolder,
    List<String> visibleIds = const [],
  }) {
    final lt = context.lt;
    final desktop = DesktopScope.isDesktop(context);
    final titleId = title['Id'] as String;
    final selected = desktop && _selectedTitleId == titleId;
    final count = library.releasedCount(title);
    final seen = library.seen(title);
    final st = library.status(titleId);
    final statusText = tr(statuses[st] ?? 'В планах');
    final sequelTicks = title['SequelDate'] as int? ?? 0;
    final metaParts = <String>[
      if (title['Kind'] is String && (title['Kind'] as String).isNotEmpty)
        tr(title['Kind'] as String),
      if (!insideFolder &&
          title['Collection'] is String &&
          (title['Collection'] as String).isNotEmpty)
        title['Collection'] as String,
      if (title['Year'] is String && (title['Year'] as String).isNotEmpty)
        title['Year'] as String,
      if (st == 'done' &&
          title['WatchedDate'] is String &&
          (title['WatchedDate'] as String).trim().isNotEmpty)
        (title['WatchedDate'] as String).trim(),
      if (library.titleRating(title) case final r?) '★ ${formatRating(r)}',
    ];

    final desktopWide = desktop && !insideFolder;

    Widget rightStatusWidget() {
      if (section != 'Тайтлы') {
        if (!desktop) {
          return Icon(Icons.chevron_right_rounded, size: 18, color: lt.quiet);
        }
        return IconButton(
          tooltip: tr('Открыть карточку'),
          visualDensity: VisualDensity.compact,
          onPressed: () => _detail(context, title),
          icon: Icon(Icons.arrow_forward_rounded, size: 16, color: lt.quiet),
        );
      }
      if (desktopWide) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (count > 0) ...[
              SizedBox(
                width: 72,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: seen / count,
                    minHeight: 4,
                    backgroundColor: lt.hover,
                    color: lt.accent,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 58,
                child: Text(
                  '$seen / $count',
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  style: TextStyle(
                    color: lt.dim,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Container(
              width: 96,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: st == 'watching'
                    ? lt.accent.withValues(alpha: 0.16)
                    : lt.raised,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                statusText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: st == 'watching' ? lt.accent : lt.dim,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: tr('Открыть карточку'),
              visualDensity: VisualDensity.compact,
              onPressed: () => _detail(context, title),
              icon: Icon(
                Icons.arrow_forward_rounded,
                size: 16,
                color: lt.quiet,
              ),
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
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
      );
    }

    Widget rowWidget({bool showInsertLine = false}) => GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapUp: desktop
          ? (d) => _showTitleContextMenu(context, title, d.globalPosition)
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showInsertLine)
            Container(
              height: 2,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: lt.accent,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          PressScale(
            enabled: !desktop,
            downScale: 0.99,
            child: Container(
              decoration: BoxDecoration(
                color: selected
                    ? (insideFolder ? lt.raised : lt.surface)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(desktop ? 14 : 16),
                border: selected ? Border.all(color: lt.edge) : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(desktop ? 14 : 16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  hoverColor: lt.hover,
                  onTap: desktop
                      ? () => setState(() => _selectedTitleId = titleId)
                      : () => _detail(context, title),
                  onDoubleTap: desktop ? () => _detail(context, title) : null,
                  onLongPress: desktop
                      ? null
                      : () {
                          LettHaptics.tap();
                          _showTitleActions(context, title);
                        },
                  borderRadius: BorderRadius.circular(desktop ? 14 : 16),
                  child: Padding(
                    padding: desktop
                        ? const EdgeInsets.fromLTRB(10, 8, 8, 8)
                        : const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                    child: Row(
                      children: [
                        CachedPoster(
                          url: title['Poster'] as String?,
                          width: desktopWide
                              ? 36
                              : (insideFolder ? 36 : 42),
                          height: desktopWide
                              ? 48
                              : (insideFolder ? 48 : 56),
                          radius: desktop ? 8 : 10,
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title['Name'] as String? ?? '',
                                maxLines: desktopWide ? 1 : 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: lt.ink,
                                  fontSize: insideFolder
                                      ? 14
                                      : (desktop ? 14.5 : 15),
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
                        rightStatusWidget(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (!desktop) return rowWidget();

    return DragTarget<String>(
      onWillAcceptWithDetails: (details) =>
          details.data.startsWith('title:') &&
          details.data.substring(6) != titleId,
      onAcceptWithDetails: (details) {
        final draggedId = details.data.substring(6);
        library.reorderTitle(section, visibleIds, draggedId, titleId);
      },
      builder: (context, candidates, _) {
        final row = rowWidget(showInsertLine: candidates.isNotEmpty);
        return Draggable<String>(
          data: 'title:$titleId',
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: Material(
            type: MaterialType.transparency,
            child: FrostedSurface(
              radius: 12,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CachedPoster(
                        url: title['Poster'] as String?,
                        width: 24,
                        height: 32,
                        radius: 6,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          title['Name'] as String? ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: lt.ink,
                            fontSize: 13,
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
          childWhenDragging: Opacity(opacity: 0.35, child: row),
          child: row,
        );
      },
    );
  }

  Future<void> _syncQueueWithWatchTime(BuildContext context) async {
    await library.sync();
    final result = await library.estimateWatchedTimes();
    if (result.updated > 0) {
      await library.sync();
    }
    if (!mounted || !context.mounted) return;
    final err = library.syncError;
    if (err != null) {
      showTopToast(context, err, error: true);
    } else {
      showTopToast(context, trSyncToast(result.updated, result.remaining));
    }
  }

  Future<void> _showQueueMoreMenu(BuildContext context, Offset position) async {
    final action = await showDesktopContextMenu<String>(context, position, [
      DesktopMenuAction(
        value: 'watched',
        label: tr('Добавить просмотренный'),
        icon: Icons.check_circle_outline_rounded,
      ),
      DesktopMenuAction(
        value: 'sync',
        label: tr('Синхронизировать сейчас'),
        icon: Icons.sync_rounded,
        dividerBefore: true,
      ),
      DesktopMenuAction(
        value: 'folder',
        label: tr('Открыть папку данных'),
        icon: Icons.folder_open_rounded,
      ),
    ]);
    if (action == null || !mounted || !context.mounted) return;
    if (action == 'watched') {
      await showAddWatchedTitleSheet(context, library);
    } else if (action == 'sync') {
      await _syncQueueWithWatchTime(context);
    } else if (action == 'folder') {
      await DesktopWindowChannel.openFolder(library.storageDirectory.path);
    }
  }

  Future<void> _showTitleContextMenu(
    BuildContext context,
    Fields title,
    Offset position,
  ) async {
    final titleId = title['Id'] as String;
    final currentStatus = library.status(titleId);
    final isVideo = category(title) == 'Тайтлы';
    final link = title['SourceUrl'] ?? title['Link'];
    final hasLink = link is String && link.trim().isNotEmpty;

    final action = await showDesktopContextMenu<String>(context, position, [
      DesktopMenuAction(
        value: 'open',
        label: tr('Открыть карточку'),
        icon: Icons.open_in_full_rounded,
      ),
      DesktopMenuAction(
        value: 'edit',
        label: tr('Редактировать тайтл'),
        icon: Icons.edit_outlined,
      ),
      DesktopMenuAction(
        value: 'collection',
        label: tr('В подборку…'),
        icon: Icons.folder_outlined,
      ),
      if (isVideo) ...[
        DesktopMenuAction(
          value: 'status:watching',
          label: tr('Статус: Смотрю'),
          icon: Icons.play_circle_outline_rounded,
          checked: currentStatus == 'watching',
          dividerBefore: true,
        ),
        DesktopMenuAction(
          value: 'status:planned',
          label: tr('Статус: В планах'),
          icon: Icons.bookmark_border_rounded,
          checked: currentStatus == 'planned',
        ),
        DesktopMenuAction(
          value: 'status:done',
          label: tr('Статус: Просмотрено'),
          icon: Icons.check_circle_outline_rounded,
          checked: currentStatus == 'done',
        ),
      ],
      DesktopMenuAction(
        value: 'sequel',
        label: tr('Дата продолжения'),
        icon: Icons.notifications_active_outlined,
        dividerBefore: true,
      ),
      if (hasLink)
        DesktopMenuAction(
          value: 'link',
          label: tr('Открыть ссылку'),
          icon: Icons.open_in_new_rounded,
        ),
      DesktopMenuAction(
        value: 'delete',
        label: tr('Удалить из очереди'),
        icon: Icons.delete_outline_rounded,
        destructive: true,
        dividerBefore: true,
      ),
    ]);
    if (action == null || !mounted || !context.mounted) return;
    switch (action) {
      case 'open':
        _detail(context, title);
      case 'edit':
        await showEditTitleSheet(context, library, title);
      case 'collection':
        await showTitleCollectionPicker(context, library, title);
      case 'status:watching':
        library.setStatus(titleId, 'watching');
      case 'status:planned':
        library.setStatus(titleId, 'planned');
      case 'status:done':
        library.setStatus(titleId, 'done');
      case 'sequel':
        await showSequelDateDialog(context, library, title);
      case 'link':
        if (link is String) {
          unawaited(device.invokeMethod<void>('openUrl', link));
        }
      case 'delete':
        final ok = await showConfirmDialog(
          context,
          title: trDeleteTitleConfirm('${title['Name']}'),
          confirmLabel: tr('Удалить'),
          destructive: true,
        );
        if (!ok || !mounted || !context.mounted) return;
        library.removeTitle(titleId);
        showTopToast(context, tr('Тайтл удалён из очереди.'));
    }
  }

  Future<void> _showCollectionContextMenu(
    BuildContext context,
    String folderName,
    Offset position,
  ) async {
    final isUnnamed = folderName.trim().isEmpty;
    if (isUnnamed) {
      final action = await showDesktopContextMenu<String>(context, position, [
        DesktopMenuAction(
          value: 'actions',
          label: tr('Назначить подборку'),
          icon: Icons.drive_file_rename_outline_rounded,
        ),
      ]);
      if (action != null && mounted && context.mounted) {
        await showCollectionActionsSheet(context, library, folderName, section);
      }
      return;
    }

    final matchingCount = library.titles
        .where((t) => (t['Collection'] as String? ?? '').trim() == folderName)
        .length;
    final action = await showDesktopContextMenu<String>(context, position, [
      DesktopMenuAction(
        value: 'actions',
        label: tr('Переименовать подборку'),
        icon: Icons.drive_file_rename_outline_rounded,
      ),
      DesktopMenuAction(
        value: 'add',
        label: tr('Добавить запись в подборку'),
        icon: Icons.add_rounded,
      ),
      DesktopMenuAction(
        value: 'clear',
        label: tr('Убрать подборку'),
        icon: Icons.folder_off_outlined,
        dividerBefore: true,
      ),
      DesktopMenuAction(
        value: 'remove',
        label: tr('Удалить подборку и записи'),
        icon: Icons.delete_outline_rounded,
        destructive: true,
      ),
    ]);
    if (action == null || !mounted || !context.mounted) return;
    switch (action) {
      case 'actions':
        await showCollectionActionsSheet(context, library, folderName, section);
      case 'add':
        await showEditTitleSheet(
          context,
          library,
          null,
          defaultCollection: folderName,
        );
      case 'clear':
        final ok = await showConfirmDialog(
          context,
          title: trClearFolderConfirmTitle(folderName),
          message: trClearFolderConfirmBody(matchingCount),
          confirmLabel: tr('Убрать'),
        );
        if (!ok || !mounted || !context.mounted) return;
        library.clearCollection(folderName);
        showTopToast(context, trClearFolderDone(folderName));
      case 'remove':
        final ok = await showConfirmDialog(
          context,
          title: trDeleteFolderConfirmTitle(folderName),
          message: trDeleteFolderConfirmBody(matchingCount),
          confirmLabel: tr('Удалить'),
          destructive: true,
        );
        if (!ok || !mounted || !context.mounted) return;
        library.removeCollection(folderName);
        showTopToast(context, trDeleteFolderDone(folderName));
    }
  }

  Future<void> _showTitleActions(BuildContext context, Fields title) async {
    final titleId = title['Id'] as String;
    final count = library.releasedCount(title);
    final seen = library.seen(title);
    final st = tr(statuses[library.status(titleId)] ?? 'В планах');
    final next = library.next(title);
    final meta = [
      if (title['Kind'] case final String kind when kind.isNotEmpty) tr(kind),
      title['Collection'],
      title['Year'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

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
                  label: tr('Редактировать тайтл'),
                  onTap: () => Navigator.pop(sheetContext, 'edit'),
                ),
                _menuTile(
                  sheetContext,
                  icon: Icons.folder_outlined,
                  label: tr('В подборку…'),
                  onTap: () => Navigator.pop(sheetContext, 'collection'),
                ),
                _menuTile(
                  sheetContext,
                  icon: Icons.notifications_active_outlined,
                  label: tr('Дата продолжения'),
                  onTap: () => Navigator.pop(sheetContext, 'sequel'),
                ),
                _menuTile(
                  sheetContext,
                  icon: Icons.open_in_full_rounded,
                  label: tr('Открыть карточку'),
                  onTap: () => Navigator.pop(sheetContext, 'open'),
                ),
                _menuTile(
                  sheetContext,
                  icon: Icons.delete_outline_rounded,
                  label: tr('Удалить'),
                  destructive: true,
                  onTap: () => Navigator.pop(sheetContext, 'delete'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null || !mounted || !context.mounted) return;
    switch (action) {
      case 'edit':
        await showEditTitleSheet(context, library, title);
      case 'collection':
        await showTitleCollectionPicker(context, library, title);
      case 'sequel':
        await showSequelDateDialog(context, library, title);
      case 'open':
        _detail(context, title);
      case 'delete':
        final ok = await showConfirmDialog(
          context,
          title: trDeleteTitleConfirm('${title['Name']}'),
          confirmLabel: tr('Удалить'),
          destructive: true,
        );
        if (!ok || !mounted || !context.mounted) return;
        library.removeTitle(titleId);
        showTopToast(context, tr('Тайтл удалён из очереди.'));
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
        onTap: () {
          LettHaptics.tap();
          onTap();
        },
      ),
    );
  }

  void _detail(BuildContext navContext, Fields title) {
    if (category(title) == 'Тайтлы') library.opened(title);
    Navigator.of(navContext).push(
      MaterialPageRoute<void>(
        builder: (_) => TitlePage(library: library, id: title['Id'] as String),
      ),
    );
  }

  void _addTitle(BuildContext navContext) async {
    final title = await Navigator.of(
      navContext,
    ).push<Fields>(MaterialPageRoute(builder: (_) => const CatalogPage()));
    if (title == null || !mounted || !navContext.mounted) return;
    library.putTitle(title);
    setState(() {
      section = 'Тайтлы';
      collection = null;
      filter = 'all';
      query = '';
      _searchController.clear();
    });
    showTopToast(navContext, tr('Добавлено в очередь.'));
    _detail(navContext, title);
  }

  Widget _tasks(BuildContext context) {
    final lt = context.lt;
    final desktop = DesktopScope.isDesktop(context);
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

    final taskItems = <Widget>[
      if (tasks.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: kTextInset),
          child: Text(
            tr('Добавьте первое дело и при необходимости назначьте напоминание.'),
            style: TextStyle(color: lt.dim, fontSize: 12.5),
          ),
        ),
      for (final task in open) _taskCard(context, task),
      if (done.isNotEmpty) ...[
        const SizedBox(height: kSectionGap),
        LettSectionLabel(tr('Выполнено')),
        for (final task in done) _taskCard(context, task),
      ],
    ];

    if (desktop) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 24, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: _heading(
                  context,
                  tr('Дела'),
                  trTasksSubtitle(open.length, done.length),
                ),
              ),
              PressScale(
                child: FilledButton.icon(
                  onPressed: () => _editTask(context),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(tr('Добавить дело')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...taskItems,
        ],
      );
    }

    return ScrolledHeaderColumn(
      key: const ValueKey('mobile-tab-tasks'),
      header: (scrolled) => LettSubpageHeader(
        title: tr('Дела'),
        scrolled: scrolled,
        back: false,
        actions: [
          PressScale(
            child: IconButton(
              tooltip: tr('Добавить дело'),
              color: lt.ink,
              onPressed: () => _editTask(context),
              icon: const Icon(Icons.add_rounded),
            ),
          ),
        ],
      ),
      body: Builder(
        builder: (scrollContext) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            kPageGutter,
            6 + HeaderInset.of(scrollContext),
            kPageGutter,
            20,
          ),
          children: [
            Text(
              trTasksSubtitle(open.length, done.length),
              style: TextStyle(color: lt.dim, fontSize: 13),
            ),
            const SizedBox(height: 14),
            ...taskItems,
          ],
        ),
      ),
    );
  }

  Widget _taskCard(BuildContext context, Fields task) {
    final lt = context.lt;
    final desktop = DesktopScope.isDesktop(context);
    final taskId = task['Id'] as String;
    final isDone = task['Done'] == true;
    final due = task['Due'] as int? ?? 0;
    final cover = task['CoverUrl'];
    final hasBanner = cover is String && _isTaskCoverUrl(cover);
    final subtasks = library.subtasksOf(task);
    final subCounts = library.subtaskCounts(task);
    final isAdding = _addingSubtaskTaskId == taskId;
    final expanded =
        isAdding ||
        (_expandedTasks.contains(taskId) && subtasks.isNotEmpty);

    void toggleExpand() {
      setState(() {
        if (_expandedTasks.contains(taskId)) {
          _expandedTasks.remove(taskId);
          if (_addingSubtaskTaskId == taskId) {
            _addingSubtaskTaskId = null;
            _addingParentSubtaskId = null;
          }
        } else {
          _expandedTasks.add(taskId);
        }
      });
    }

    void startAddSubtask({String? parentId}) {
      _subtaskController.clear();
      setState(() {
        _expandedTasks.add(taskId);
        if (parentId != null) _collapsedSubtasks.remove(parentId);
        _addingSubtaskTaskId = taskId;
        _addingParentSubtaskId = parentId;
      });
    }

    void submitInlineSubtask() {
      final text = _subtaskController.text.trim();
      if (text.isEmpty) {
        setState(() {
          _addingSubtaskTaskId = null;
          _addingParentSubtaskId = null;
        });
        return;
      }
      library.addSubtask(
        taskId,
        parentSubtaskId: _addingParentSubtaskId,
        name: text,
      );
      _subtaskController.clear();
      setState(() {
        _expandedTasks.add(taskId);
        _addingSubtaskTaskId = null;
        _addingParentSubtaskId = null;
      });
    }

    final rightControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 32,
          height: 32,
          child: subtasks.isEmpty
              ? null
              : PressScale(
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: expanded
                        ? tr('Свернуть подзадачи')
                        : tr('Показать подзадачи'),
                    onPressed: toggleExpand,
                    icon: AnimatedRotation(
                      turns: expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.expand_more_rounded,
                        size: 20,
                        color: lt.dim,
                      ),
                    ),
                  ),
                ),
        ),
        SizedBox(
          width: 32,
          height: 32,
          child: PressScale(
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: tr('Добавить подзадачу'),
              onPressed: () => startAddSubtask(),
              icon: Icon(Icons.add_rounded, size: 19, color: lt.dim),
            ),
          ),
        ),
        SizedBox(
          width: 32,
          height: 32,
          child: Builder(
            builder: (moreCtx) => PressScale(
              child: IconButton(
                padding: EdgeInsets.zero,
                tooltip: tr('Действия с делом'),
                onPressed: () {
                  final box = moreCtx.findRenderObject() as RenderBox?;
                  final pos = box != null
                      ? box.localToGlobal(Offset(0, box.size.height + 4))
                      : Offset.zero;
                  unawaited(
                    _showTaskContextMenu(
                      context,
                      task,
                      pos,
                      onAddSubtask: () => startAddSubtask(),
                    ),
                  );
                },
                icon: Icon(Icons.more_horiz_rounded, size: 19, color: lt.dim),
              ),
            ),
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: desktop
            ? (d) => _showTaskContextMenu(
                context,
                task,
                d.globalPosition,
                onAddSubtask: () => startAddSubtask(),
              )
            : null,
        child: PressScale(
          downScale: 0.992,
          child: Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: lt.edge),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasBanner)
                  InkWell(
                    onTap: () => _editTask(context, task),
                    child: TaskBannerImage(url: cover, height: 112),
                  ),
                InkWell(
                  hoverColor: lt.hover.withValues(alpha: 0.45),
                  onTap: () => _editTask(context, task),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 34,
                          height: 34,
                          child: PressScale(
                            downScale: 0.9,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              tooltip: isDone
                                  ? tr('Вернуть в список')
                                  : tr('Выполнить дело'),
                              onPressed: () {
                                if (isDone) {
                                  LettHaptics.tap();
                                } else {
                                  LettHaptics.doubleTap();
                                }
                                library.setTaskDone(taskId, !isDone);
                                showTopToast(
                                  context,
                                  !isDone
                                      ? tr('Дело выполнено.')
                                      : tr('Дело возвращено.'),
                                );
                              },
                              icon: Icon(
                                isDone
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color: isDone ? lt.accent : lt.dim,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                task['Name'] as String? ?? '',
                                style: TextStyle(
                                  color: isDone ? lt.dim : lt.ink,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  decoration: isDone
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    due == 0
                                        ? tr('Без напоминания')
                                        : formatDate(fromTicks(due)),
                                    style: TextStyle(
                                      color: due > 0 && !isDone
                                          ? lt.accent
                                          : lt.dim,
                                      fontSize: 12,
                                    ),
                                  ),
                                  if (subCounts.total > 0)
                                    GestureDetector(
                                      onTap: toggleExpand,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color:
                                              subCounts.done == subCounts.total
                                              ? lt.accent.withValues(
                                                  alpha: 0.16,
                                                )
                                              : lt.raised,
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Text(
                                          '${subCounts.done} / ${subCounts.total}',
                                          style: TextStyle(
                                            color:
                                                subCounts.done ==
                                                    subCounts.total
                                                ? lt.accent
                                                : lt.dim,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        rightControls,
                      ],
                    ),
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: expanded
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Divider(
                              color: lt.edge.withValues(alpha: 0.7),
                              height: 1,
                              indent: 14,
                              endIndent: 14,
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                12,
                                6,
                                10,
                                10,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _buildSubtaskTree(
                                    context,
                                    taskId: taskId,
                                    nodes: subtasks,
                                    depth: 0,
                                    onAddChild: (parentId) =>
                                        startAddSubtask(parentId: parentId),
                                  ),
                                  if (isAdding &&
                                      _addingParentSubtaskId == null)
                                    _inlineSubtaskField(
                                      lt,
                                      depth: 0,
                                      hint: tr('Новая подзадача…'),
                                      onSubmit: submitInlineSubtask,
                                      onCancel: () => setState(() {
                                        _addingSubtaskTaskId = null;
                                        _addingParentSubtaskId = null;
                                      }),
                                    ),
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
        ),
      ),
    );
  }

  Widget _inlineSubtaskField(
    LettTheme lt, {
    required int depth,
    required String hint,
    required VoidCallback onSubmit,
    required VoidCallback onCancel,
  }) => Padding(
    padding: EdgeInsets.fromLTRB(depth * 20.0 + 4, 6, 4, 2),
    child: Row(
      children: [
        Icon(Icons.radio_button_unchecked_rounded, size: 18, color: lt.quiet),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _subtaskController,
            autofocus: true,
            onSubmitted: (_) => onSubmit(),
            style: TextStyle(color: lt.ink, fontSize: 13.5),
            decoration: InputDecoration(
              hintText: hint,
              isDense: true,
              filled: true,
              fillColor: lt.raised,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: lt.edge),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: lt.edge),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: lt.accent),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: tr('Добавить'),
          visualDensity: VisualDensity.compact,
          onPressed: onSubmit,
          icon: Icon(Icons.check_rounded, size: 18, color: lt.accent),
        ),
        IconButton(
          tooltip: tr('Отмена'),
          visualDensity: VisualDensity.compact,
          onPressed: onCancel,
          icon: Icon(Icons.close_rounded, size: 17, color: lt.dim),
        ),
      ],
    ),
  );

  Widget _buildSubtaskTree(
    BuildContext context, {
    required String taskId,
    required List<Fields> nodes,
    required int depth,
    required ValueChanged<String> onAddChild,
  }) {
    final lt = context.lt;
    final desktop = DesktopScope.isDesktop(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final node in nodes) ...[
          Builder(
            builder: (context) {
              final subId = node['Id'] as String;
              final subDone = node['Done'] == true;
              final subName = node['Name'] as String? ?? '';
              final children = (node['Children'] as List<Fields>?) ?? const [];
              final hasChildren = children.isNotEmpty;
              final branchCollapsed = _collapsedSubtasks.contains(subId);
              final addingHere =
                  _addingSubtaskTaskId == taskId &&
                  _addingParentSubtaskId == subId;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onSecondaryTapUp: desktop
                        ? (d) => _showSubtaskContextMenu(
                            context,
                            taskId: taskId,
                            subId: subId,
                            name: subName,
                            done: subDone,
                            position: d.globalPosition,
                            onAddChild: () => onAddChild(subId),
                          )
                        : null,
                    // На телефоне то же меню открывается долгим нажатием.
                    onLongPressStart: desktop
                        ? null
                        : (d) {
                            LettHaptics.tap();
                            unawaited(
                              _showSubtaskContextMenu(
                                context,
                                taskId: taskId,
                                subId: subId,
                                name: subName,
                                done: subDone,
                                position: d.globalPosition,
                                onAddChild: () => onAddChild(subId),
                              ),
                            );
                          },
                    child: Padding(
                      padding: EdgeInsets.only(left: depth * 20.0),
                      child: PressFill(
                      child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 3,
                      ),
                      decoration: depth > 0
                          ? BoxDecoration(
                              border: Border(
                                left: BorderSide(color: lt.edge, width: 1),
                              ),
                            )
                          : null,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 28,
                            height: 28,
                            child: PressScale(
                              downScale: 0.9,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                tooltip: subDone
                                    ? tr('Снять отметку')
                                    : tr('Выполнить'),
                                onPressed: () => library.toggleSubtask(
                                  taskId,
                                  subId,
                                  !subDone,
                                ),
                                icon: Icon(
                                  subDone
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 19,
                                  color: subDone ? lt.accent : lt.dim,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  library.toggleSubtask(taskId, subId, !subDone),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Text(
                                  subName,
                                  style: TextStyle(
                                    color: subDone ? lt.dim : lt.ink,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    decoration: subDone
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (hasChildren)
                            SizedBox(
                              width: 26,
                              height: 26,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                tooltip: branchCollapsed
                                    ? tr('Развернуть ветку')
                                    : tr('Свернуть ветку'),
                                onPressed: () => setState(() {
                                  if (branchCollapsed) {
                                    _collapsedSubtasks.remove(subId);
                                  } else {
                                    _collapsedSubtasks.add(subId);
                                  }
                                }),
                                icon: Icon(
                                  branchCollapsed
                                      ? Icons.chevron_right_rounded
                                      : Icons.expand_more_rounded,
                                  size: 17,
                                  color: lt.dim,
                                ),
                              ),
                            ),
                          SizedBox(
                            width: 26,
                            height: 26,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              tooltip: tr('Добавить вложенную подзадачу'),
                              onPressed: () => onAddChild(subId),
                              icon: Icon(
                                Icons.add_rounded,
                                size: 16,
                                color: lt.dim,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 26,
                            height: 26,
                            child: IconButton(
                              key: ValueKey('subtask-delete-$subId'),
                              padding: EdgeInsets.zero,
                              tooltip: tr('Удалить подпункт'),
                              onPressed: () => _deleteSubtask(
                                context,
                                taskId: taskId,
                                subId: subId,
                                name: subName,
                                hasChildren: hasChildren,
                              ),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: lt.dim,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ),
                    ),
                  ),
                  if (addingHere)
                    _inlineSubtaskField(
                      lt,
                      depth: depth + 1,
                      hint: tr('Вложенная подзадача…'),
                      onSubmit: () {
                        final text = _subtaskController.text.trim();
                        if (text.isNotEmpty) {
                          library.addSubtask(
                            taskId,
                            parentSubtaskId: subId,
                            name: text,
                          );
                        }
                        _subtaskController.clear();
                        setState(() {
                          _addingSubtaskTaskId = null;
                          _addingParentSubtaskId = null;
                        });
                      },
                      onCancel: () => setState(() {
                        _addingSubtaskTaskId = null;
                        _addingParentSubtaskId = null;
                      }),
                    ),
                  if (hasChildren && !branchCollapsed)
                    _buildSubtaskTree(
                      context,
                      taskId: taskId,
                      nodes: children,
                      depth: depth + 1,
                      onAddChild: onAddChild,
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }

  Future<void> _showSubtaskContextMenu(
    BuildContext context, {
    required String taskId,
    required String subId,
    required String name,
    required bool done,
    required Offset position,
    required VoidCallback onAddChild,
  }) async {
    final action = await showDesktopContextMenu<String>(context, position, [
      DesktopMenuAction(
        value: 'toggle',
        label: done ? tr('Вернуть в список') : tr('Выполнить'),
        icon: done ? Icons.undo_rounded : Icons.check_circle_outline_rounded,
      ),
      DesktopMenuAction(
        value: 'child',
        label: tr('Добавить подзадачу'),
        icon: Icons.subdirectory_arrow_right_rounded,
      ),
      DesktopMenuAction(
        value: 'rename',
        label: tr('Переименовать'),
        icon: Icons.edit_outlined,
      ),
      DesktopMenuAction(
        value: 'delete',
        label: tr('Удалить'),
        icon: Icons.delete_outline_rounded,
        destructive: true,
        dividerBefore: true,
      ),
    ]);
    if (action == null || !mounted || !context.mounted) return;
    switch (action) {
      case 'toggle':
        library.toggleSubtask(taskId, subId, !done);
      case 'child':
        onAddChild();
      case 'rename':
        final renamed = await _promptRenameSubtask(context, name);
        if (renamed != null && mounted) {
          library.renameSubtask(taskId, subId, renamed);
        }
      case 'delete':
        await _deleteSubtask(
          context,
          taskId: taskId,
          subId: subId,
          name: name,
          hasChildren: _subtaskHasChildren(taskId, subId),
        );
    }
  }

  bool _subtaskHasChildren(String taskId, String subId) {
    final item = library.task(taskId);
    if (item == null) return false;
    bool walk(List<Fields> nodes) {
      for (final node in nodes) {
        final children = node['Children'] as List<Fields>;
        if (node['Id'] == subId) return children.isNotEmpty;
        if (walk(children)) return true;
      }
      return false;
    }

    return walk(library.subtasksOf(item));
  }

  /// Удалить один подпункт дела. Если у него есть вложенные — сначала спросить.
  Future<void> _deleteSubtask(
    BuildContext context, {
    required String taskId,
    required String subId,
    required String name,
    required bool hasChildren,
  }) async {
    if (hasChildren) {
      final ok = await showConfirmDialog(
        context,
        title: trDeleteSubtaskConfirm(name),
        confirmLabel: tr('Удалить'),
        destructive: true,
      );
      if (!ok || !mounted || !context.mounted) return;
    }
    LettHaptics.tap();
    library.removeSubtask(taskId, subId);
    if (context.mounted) showTopToast(context, tr('Подпункт удалён.'));
  }

  Future<String?> _promptRenameSubtask(BuildContext context, String initial) {
    final lt = context.lt;
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: lt.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: lt.edge),
        ),
        title: Text(
          tr('Переименовать подзадачу'),
          style: TextStyle(color: lt.ink, fontWeight: FontWeight.w700),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (v) {
            final t = v.trim();
            if (t.isNotEmpty) Navigator.pop(dialogContext, t);
          },
          decoration: InputDecoration(
            labelText: tr('Название'),
            fillColor: lt.raised,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('Отмена')),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () {
                final t = ctrl.text.trim();
                if (t.isNotEmpty) Navigator.pop(dialogContext, t);
              },
              child: Text(tr('Сохранить')),
            ),
          ),
        ],
      ),
    ).whenComplete(ctrl.dispose);
  }

  Future<void> _showTaskContextMenu(
    BuildContext context,
    Fields task,
    Offset position, {
    VoidCallback? onAddSubtask,
  }) async {
    final isDone = task['Done'] == true;
    final action = await showDesktopContextMenu<String>(context, position, [
      DesktopMenuAction(
        value: 'toggle',
        label: isDone ? tr('Вернуть в список') : tr('Выполнить'),
        icon: isDone ? Icons.undo_rounded : Icons.check_circle_outline_rounded,
      ),
      if (onAddSubtask != null)
        DesktopMenuAction(
          value: 'subtask',
          label: tr('Добавить подзадачу'),
          icon: Icons.subdirectory_arrow_right_rounded,
        ),
      DesktopMenuAction(
        value: 'edit',
        label: tr('Изменить дело'),
        icon: Icons.edit_outlined,
      ),
      DesktopMenuAction(
        value: 'delete',
        label: tr('Удалить'),
        icon: Icons.delete_outline_rounded,
        destructive: true,
        dividerBefore: true,
      ),
    ]);
    if (action == null || !mounted || !context.mounted) return;
    final taskId = task['Id'] as String;
    switch (action) {
      case 'toggle':
        if (isDone) {
          LettHaptics.tap();
        } else {
          LettHaptics.doubleTap();
        }
        library.setTaskDone(taskId, !isDone);
        showTopToast(
          context,
          !isDone ? tr('Дело выполнено.') : tr('Дело возвращено.'),
        );
      case 'subtask':
        onAddSubtask?.call();
      case 'edit':
        await _editTask(context, task);
      case 'delete':
        final ok = await showConfirmDialog(
          context,
          title: trDeleteTaskConfirm('${task['Name']}'),
          confirmLabel: tr('Удалить'),
          destructive: true,
        );
        if (ok && mounted && context.mounted) {
          library.removeTask(taskId);
          showTopToast(context, tr('Дело удалено.'));
        }
    }
  }

  Future<void> _editTask(BuildContext navContext, [Fields? task]) async {
    final edit = await showAdaptiveModal<Fields>(
      navContext,
      maxWidth: 480,
      builder: (_) => TaskEditor(task: task),
    );
    if (edit == null || !mounted || !navContext.mounted) return;
    if (edit['removed'] == true) {
      final ok = await showConfirmDialog(
        navContext,
        title: trDeleteTaskConfirm('${task!['Name']}'),
        confirmLabel: tr('Удалить'),
        destructive: true,
      );
      if (ok && mounted && navContext.mounted) {
        library.removeTask(task['Id'] as String);
        showTopToast(navContext, tr('Дело удалено.'));
      }
      return;
    }
    if ((edit['Due'] as int?) != null && edit['Due'] != 0) await enableAlerts();
    if (task != null) {
      final current = library.task(task['Id'] as String);
      if (current == null) return;
      edit['Done'] = current['Done'] == true;
      edit.remove('CompletedAt');
      if (current['CompletedAt'] case final int completedAt) {
        edit['CompletedAt'] = completedAt;
      }
    }
    library.putTask(edit);
    if (mounted && navContext.mounted) {
      showTopToast(
        navContext,
        task == null ? tr('Дело добавлено.') : tr('Дело обновлено.'),
      );
    }
  }

  /// Начала периодов для «За всё время»: по месяцам с первой записи,
  /// а если это больше трёх лет — по годам.
  List<DateTime> _allTimeStarts(DateTime now) {
    var earliest = ticks(DateTime(now.year, now.month));
    for (final entry in library.history) {
      final at = entry['At'];
      if (at is int && at > 0 && at < earliest) earliest = at;
    }
    for (final task in library.tasks) {
      final at = task['CompletedAt'];
      if (at is int && at > 0 && at <= 3155378975999999999 && at < earliest) {
        earliest = at;
      }
    }
    final first = fromTicks(earliest);
    final months = (now.year - first.year) * 12 + now.month - first.month + 1;
    if (months > 36) {
      return [for (var y = first.year; y <= now.year; y++) DateTime(y)];
    }
    final count = math.max(months, 2);
    return List.generate(
      count,
      (i) => DateTime(now.year, now.month + i - count + 1),
    );
  }

  Widget _stats(BuildContext context) {
    final lt = context.lt;
    final now = DateTime.now();
    DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
    final today = day(0);
    final until = day(1);
    final starts = switch (_statsPeriod) {
      _StatsPeriod.week => List.generate(7, (i) => day(i - 6)),
      _StatsPeriod.month => List.generate(30, (i) => day(i - 29)),
      _StatsPeriod.year => List.generate(
        12,
        (i) => DateTime(now.year, now.month + i - 11),
      ),
      _StatsPeriod.all => _allTimeStarts(now),
    };
    final allYearly =
        _statsPeriod == _StatsPeriod.all &&
        starts.length > 1 &&
        starts[1].year != starts[0].year;
    String twoDigitsLabel(int n) => n.toString().padLeft(2, '0');
    String bucketLabel(DateTime d) => switch (_statsPeriod) {
      _StatsPeriod.year => twoDigitsLabel(d.month),
      _StatsPeriod.all =>
        allYearly ? '${d.year}' : '${twoDigitsLabel(d.month)}.${d.year % 100}',
      _ => '${twoDigitsLabel(d.day)}.${twoDigitsLabel(d.month)}',
    };
    final fromTicksUtc = starts.map(ticks).toList();
    final untilTicks = ticks(until);
    int bucket(int at) => at >= untilTicks
        ? -1
        : fromTicksUtc.lastIndexWhere((start) => start <= at);

    final history = library.history.where((entry) {
      final at = entry['At'];
      return at is int && at >= fromTicksUtc.first && at < untilTicks;
    }).toList()..sort((a, b) => (b['At'] as int).compareTo(a['At'] as int));
    var watchedCount = 0;
    var minutes = 0;
    var opens = 0;
    final watchedByPeriod = List<int>.filled(starts.length, 0);
    final minutesByPeriod = List<int>.filled(starts.length, 0);
    for (final entry in history) {
      final action = entry['Action'];
      final index = bucket(entry['At'] as int);
      if (action == 'opened') opens++;
      if (action == 'watched') {
        watchedCount++;
        watchedByPeriod[index]++;
      } else if (action == 'time') {
        final retroEps = (entry['Episodes'] as num?)?.toInt() ?? 0;
        if (retroEps > 0) {
          watchedCount += retroEps;
          watchedByPeriod[index] += retroEps;
        }
      }
      if (action == 'watched' || action == 'time') {
        final watchedMinutes = (entry['Minutes'] as num?)?.toInt() ?? 0;
        minutes += watchedMinutes;
        minutesByPeriod[index] += watchedMinutes;
      }
    }

    var openTasks = 0;
    var totalDone = 0;
    var undated = 0;
    final completedByPeriod = List<int>.filled(starts.length, 0);
    for (final task in library.tasks) {
      if (task['Done'] != true) {
        openTasks++;
        continue;
      }
      totalDone++;
      final at = task['CompletedAt'];
      if (at is! int || at <= 0 || at > 3155378975999999999) {
        undated++;
        continue;
      }
      final index = bucket(at);
      if (index >= 0) completedByPeriod[index]++;
    }
    final completed = completedByPeriod.fold<int>(
      0,
      (total, count) => total + count,
    );

    final timeDisplay = trDurationMinutes(minutes);

    Widget hint(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(kTextInset, 8, kTextInset, 0),
      child: Text(text, style: TextStyle(color: lt.dim, fontSize: 12.5)),
    );

    Widget metrics(List<(String, String)> items) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            _metric(context, items[i].$1, items[i].$2),
          ],
        ],
      ),
    );

    String chartTooltip(int index, int count) {
      final start = starts[index];
      final next = index + 1 == starts.length ? until : starts[index + 1];
      final end = DateTime(next.year, next.month, next.day - 1);
      return start == end
          ? '${formatShortDate(start)}: $count'
          : '${formatShortDate(start)} — ${formatShortDate(end)}: $count';
    }

    Widget chart(List<int> values) {
      final maximum = math.max(1, values.reduce(math.max));
      final count = starts.length;
      final dense = count > 12;
      return Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: lt.edge),
        ),
        child: Padding(
          padding: const EdgeInsets.all(kCardInset),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final avail = constraints.maxWidth;
              if (dense) {
                final fitsViewport = avail >= 420;
                final barWidth = fitsViewport
                    ? ((avail / count) * 0.56).clamp(6.0, 14.0)
                    : 10.0;
                final tickIndices = <int>[
                  0,
                  (count * 0.25).round(),
                  (count * 0.5).round(),
                  (count * 0.75).round(),
                  count - 1,
                ];
                final barsRow = Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < count; i++)
                      if (fitsViewport)
                        Expanded(
                          child: Tooltip(
                            message: chartTooltip(i, values[i]),
                            child: _dayBar(
                              context,
                              label: '',
                              valueLabel: '${values[i]}',
                              ratio: values[i] / maximum,
                              active: values[i] > 0,
                              isToday: i == count - 1,
                              barWidth: barWidth,
                              showValueLabel: false,
                              showDateLabel: false,
                            ),
                          ),
                        )
                      else
                        SizedBox(
                          width: 22,
                          child: Tooltip(
                            message: chartTooltip(i, values[i]),
                            child: _dayBar(
                              context,
                              label:
                                  (i == 0 || i == count - 1 || i % 5 == 0)
                                  ? (_statsPeriod == _StatsPeriod.all
                                        ? bucketLabel(starts[i])
                                        : '${starts[i].day}')
                                  : '',
                              valueLabel: '${values[i]}',
                              ratio: values[i] / maximum,
                              active: values[i] > 0,
                              isToday: i == count - 1,
                              barWidth: barWidth,
                              showValueLabel: false,
                              labelFontSize: 10.5,
                            ),
                          ),
                        ),
                  ],
                );
                if (!fitsViewport) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: barsRow,
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    barsRow,
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final idx in tickIndices)
                          Text(
                            bucketLabel(starts[idx]),
                            style: TextStyle(
                              color: idx == count - 1 ? lt.accent : lt.dim,
                              fontSize: 11,
                              fontWeight: idx == count - 1
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              }
              final barWidth = ((avail / count) * 0.48).clamp(18.0, 38.0);
              final groupMaxWidth = math.min(
                avail,
                count * (barWidth + 34),
              );
              return Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: groupMaxWidth),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < count; i++)
                        Expanded(
                          child: Tooltip(
                            message: chartTooltip(i, values[i]),
                            child: _dayBar(
                              context,
                              label: bucketLabel(starts[i]),
                              valueLabel: '${values[i]}',
                              ratio: values[i] / maximum,
                              active: values[i] > 0,
                              isToday: i == count - 1,
                              barWidth: barWidth,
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

    final desktop = DesktopScope.isDesktop(context);
    final periodChips = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final period in _StatsPeriod.values)
          ChoiceChip(
            shape: const StadiumBorder(),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            label: Text(tr(period.label)),
            selected: period == _statsPeriod,
            onSelected: (selected) {
              if (selected) setState(() => _statsPeriod = period);
            },
          ),
      ],
    );

    final watchModeChips = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (label, showMinutes) in [
          (tr('Эпизоды'), false),
          (tr('Минуты'), true),
        ])
          ChoiceChip(
            shape: const StadiumBorder(),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            label: Text(label),
            selected: showMinutes == _chartWatchMinutes,
            onSelected: (selected) {
              if (selected) {
                setState(() => _chartWatchMinutes = showMinutes);
              }
            },
          ),
      ],
    );

    final recentEntries = history.take(30).toList();

    Widget buildStatsBody(double topPad) => LayoutBuilder(
      builder: (context, constraints) {
        final wide = desktop && constraints.maxWidth >= 900;
        final tasksSection = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              SizedBox(
                height: 46,
                child: Row(
                  children: [LettSectionLabel(tr('Дела'))],
                ),
              )
            else
              LettSectionLabel(tr('Дела')),
            metrics([
              ('$completed', tr('Выполнено за период')),
              ('$openTasks', tr('Открыто сейчас')),
              ('$totalDone', tr('Всего выполнено')),
            ]),
            const SizedBox(height: 8),
            chart(completedByPeriod),
            if (undated > 0) hint(trUndatedCompleted(undated)),
          ],
        );

        final watchSection = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              SizedBox(
                height: 46,
                child: Row(
                  children: [
                    Expanded(
                      child: LettSectionLabel(tr('История просмотра')),
                    ),
                    watchModeChips,
                  ],
                ),
              )
            else
              LettSectionLabel(tr('История просмотра')),
            metrics([
              ('$watchedCount', tr('Просмотрено серий')),
              (timeDisplay, tr('Время просмотра')),
              ('$opens', tr('Открытий тайтлов')),
            ]),
            if (!wide) ...[
              const SizedBox(height: 8),
              watchModeChips,
            ],
            const SizedBox(height: 8),
            chart(_chartWatchMinutes ? minutesByPeriod : watchedByPeriod),
          ],
        );

        return ListView(
          physics: desktop ? null : const AlwaysScrollableScrollPhysics(),
          padding: desktop
              ? const EdgeInsets.fromLTRB(16, 6, 24, 24)
              : EdgeInsets.fromLTRB(kPageGutter, 6 + topPad, kPageGutter, 20),
          children: [
            if (desktop)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                runSpacing: 12,
                children: [
                  _heading(
                    context,
                    tr('Статистика'),
                    tr('История просмотра и дела'),
                  ),
                  periodChips,
                ],
              )
            else ...[
              Text(
                tr('История просмотра и дела'),
                style: TextStyle(color: lt.dim, fontSize: 13),
              ),
              const SizedBox(height: 12),
              periodChips,
            ],
            // Диапазон дат — вровень с заголовком, без отступа подсказок.
            Padding(
              padding: EdgeInsets.only(top: desktop ? 4 : 8),
              child: Text(
                '${formatShortDate(starts.first)} — ${formatShortDate(today)}',
                style: TextStyle(color: lt.dim, fontSize: 12.5),
              ),
            ),
            const SizedBox(height: kSectionGap),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: tasksSection),
                  const SizedBox(width: 16),
                  Expanded(child: watchSection),
                ],
              )
            else ...[
              tasksSection,
              const SizedBox(height: kSectionGap),
              watchSection,
            ],
            const SizedBox(height: kSectionGap),
            LettSectionLabel(tr('Недавнее')),
            if (recentEntries.isEmpty)
              hint(tr('За этот период записей просмотра нет.'))
            else
              for (final entry in recentEntries) _recentRow(context, entry),
          ],
        );
      },
    );

    if (desktop) return buildStatsBody(0);

    return ScrolledHeaderColumn(
      key: const ValueKey('mobile-tab-stats'),
      header: (scrolled) => LettSubpageHeader(
        title: tr('Статистика'),
        scrolled: scrolled,
        back: false,
      ),
      body: Builder(
        builder: (scrollContext) =>
            buildStatsBody(HeaderInset.of(scrollContext)),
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
    double barWidth = 24,
    bool showValueLabel = true,
    bool showDateLabel = true,
    double labelFontSize = 11.5,
  }) {
    final lt = context.lt;
    const barHeight = 82.0;
    final fillHeight = active ? math.max(6.0, ratio * barHeight) : 4.0;
    final barRadius = barWidth <= 14 ? 5.0 : 8.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showValueLabel) ...[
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
        ],
        Container(
          width: barWidth,
          height: barHeight,
          decoration: BoxDecoration(
            color: lt.raised,
            borderRadius: BorderRadius.circular(barRadius),
          ),
          alignment: Alignment.bottomCenter,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: barWidth,
            height: fillHeight,
            decoration: BoxDecoration(
              color: active ? lt.accent : lt.edge,
              borderRadius: BorderRadius.circular(barRadius),
            ),
          ),
        ),
        if (showDateLabel) ...[
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isToday ? lt.accent : lt.dim,
              fontSize: labelFontSize,
              fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }

  Widget _recentRow(BuildContext context, Fields entry) {
    final lt = context.lt;
    final desktop = DesktopScope.isDesktop(context);
    final action = entry['Action'] as String?;
    final mins = entry['Minutes'] as int? ?? 0;
    final eps = (entry['Episodes'] as num?)?.toInt() ?? 0;
    final actionLabel = switch (action) {
      'watched' => tr('Просмотрено'),
      'time' => eps > 0 ? tr('Просмотрено') : trWatchTimeViewBadge(mins),
      'link' => tr('Открыта ссылка'),
      _ => tr('Открыто'),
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

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapUp: desktop && saved != null
          ? (d) => _showRecentContextMenu(context, saved, d.globalPosition)
          : null,
      child: PressScale(
        downScale: 0.99,
        enabled: saved != null,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 2),
          onTap: saved == null ? null : () => _detail(context, saved),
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
      ),
    );
  }

  Future<void> _showRecentContextMenu(
    BuildContext context,
    Fields saved,
    Offset position,
  ) async {
    final action = await showDesktopContextMenu<String>(context, position, [
      DesktopMenuAction(
        value: 'open',
        label: tr('Открыть карточку'),
        icon: Icons.open_in_full_rounded,
      ),
    ]);
    if (action == 'open' && mounted && context.mounted) {
      _detail(context, saved);
    }
  }
}

class _FloatingContinueCard extends StatefulWidget {
  const _FloatingContinueCard({
    required this.library,
    required this.title,
    required this.desktop,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onContinue,
    super.key,
  });

  final MobileLibrary library;
  final Fields title;
  final bool desktop;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final VoidCallback onContinue;

  @override
  State<_FloatingContinueCard> createState() => _FloatingContinueCardState();
}

class _FloatingContinueCardState extends State<_FloatingContinueCard>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _notesController = TextEditingController(
    text: widget.title['Notes'] as String? ?? '',
  );
  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final Animation<double> _pulse = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: 0.965).chain(
        CurveTween(curve: Curves.easeOutCubic),
      ),
      weight: 40,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 0.965, end: 1.0).chain(
        CurveTween(curve: Curves.easeOutCubic),
      ),
      weight: 60,
    ),
  ]).animate(_pulseController);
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
    if (oldWidget.expanded != widget.expanded &&
        !MediaQuery.disableAnimationsOf(context)) {
      _pulseController.forward(from: 0);
    }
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
    _pulseController.dispose();
    _notesFocus.removeListener(_onFocusChange);
    _notesFocus.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _showContinueContextMenu(
    BuildContext context,
    Offset position,
  ) async {
    final action = await showDesktopContextMenu<String>(context, position, [
      DesktopMenuAction(
        value: 'open',
        label: tr('Открыть карточку'),
        icon: Icons.open_in_full_rounded,
      ),
      DesktopMenuAction(
        value: 'toggle',
        label: widget.expanded ? tr('Свернуть панель') : tr('Развернуть панель'),
        icon: widget.expanded
            ? Icons.keyboard_arrow_down_rounded
            : Icons.keyboard_arrow_up_rounded,
      ),
      DesktopMenuAction(
        value: 'edit',
        label: tr('Редактировать тайтл'),
        icon: Icons.edit_outlined,
        dividerBefore: true,
      ),
      DesktopMenuAction(
        value: 'sequel',
        label: tr('Дата продолжения'),
        icon: Icons.notifications_active_outlined,
      ),
    ]);
    if (action == null || !mounted || !context.mounted) return;
    switch (action) {
      case 'open':
        widget.onContinue();
      case 'toggle':
        widget.onToggleExpanded();
      case 'edit':
        await showEditTitleSheet(context, widget.library, widget.title);
      case 'sequel':
        await showSequelDateDialog(context, widget.library, widget.title);
    }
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
      if (title['Kind'] case final String kind when kind.isNotEmpty) tr(kind),
      title['Year'],
      title['Collection'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    final subLabel = next != null
        ? episodeLabel(next)
        : meta.isNotEmpty
        ? meta
        : tr('Продолжить просмотр');

    final cardContent = Padding(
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
                              trWatchingBadge(seen, count),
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
                                hintText: tr('Заметки к тайтлу…'),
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
                            _ContinueRatingRow(
                              library: widget.library,
                              title: title,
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
                                      onTap: () => showSequelDateDialog(
                                        context,
                                        widget.library,
                                        title,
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
                                                    ? trSequelHeader(
                                                        formatShortDate(
                                                          sequelDate,
                                                        ),
                                                      )
                                                    : tr('Продолжение будет'),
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
                        message: tr('Сведения о тайтле'),
                        child: Material(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('continue-toggle'),
                            onTap: () {
                              if (widget.expanded) {
                                LettHaptics.tap();
                              } else {
                                LettHaptics.doubleTap();
                              }
                              widget.onToggleExpanded();
                            },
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
                        key: const ValueKey('continue-play'),
                        onTap: () {
                          LettHaptics.tap();
                          widget.onContinue();
                        },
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
                                tr('Продолжить'),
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
                  const SizedBox(width: 6),
                ],
              ),
            ],
          ),
        );
    final shadows = [
      BoxShadow(
        color: Colors.black.withValues(alpha: lt.isLight ? 0.14 : 0.42),
        blurRadius: 22,
        offset: const Offset(0, 8),
      ),
    ];

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapUp: widget.desktop
          ? (d) => _showContinueContextMenu(context, d.globalPosition)
          : null,
      child: widget.desktop
          ? ScaleTransition(
              scale: _pulse,
              child: PressScale(
                downScale: 0.975,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: lt.surface.withValues(alpha: 0.96),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: lt.edge),
                    boxShadow: shadows,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Material(
                      type: MaterialType.transparency,
                      child: cardContent,
                    ),
                  ),
                ),
              ),
            )
          : ScaleTransition(
              scale: _pulse,
              child: PressScale(
                downScale: 0.975,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: lt.surface,
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: shadows,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: cardContent,
                  ),
                ),
              ),
            ),
    );
  }
}

class _CollectionCardShell extends StatefulWidget {
  const _CollectionCardShell({
    required this.surfaceColor,
    required this.borderColor,
    required this.borderWidth,
    required this.header,
    required this.expandedBody,
  });

  final Color surfaceColor;
  final Color borderColor;
  final double borderWidth;
  final Widget header;
  final Widget? expandedBody;

  @override
  State<_CollectionCardShell> createState() => _CollectionCardShellState();
}

class _CollectionCardShellState extends State<_CollectionCardShell> {
  bool _headerPressed = false;

  void _setPressed(bool next) {
    if (_headerPressed == next || !mounted) return;
    setState(() => _headerPressed = next);
  }

  @override
  Widget build(BuildContext context) {
    final animate = !MediaQuery.disableAnimationsOf(context);
    return AnimatedScale(
      scale: animate && _headerPressed ? 0.985 : 1.0,
      duration: animate ? const Duration(milliseconds: 110) : Duration.zero,
      curve: Curves.easeOutCubic,
      child: Container(
        decoration: BoxDecoration(
          color: widget.surfaceColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: widget.borderColor,
            width: widget.borderWidth,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => _setPressed(true),
              onPointerUp: (_) => _setPressed(false),
              onPointerCancel: (_) => _setPressed(false),
              child: widget.header,
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: widget.expandedBody ?? const SizedBox.shrink(),
            ),
          ],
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
  bool _ratingCriteriaExpanded = false;
  final _ratingCriteriaHeight = _HeightSink();
  double? _draftRating;
  Map<String, double> _draftCriteria = {};
  bool _ratingDirty = false;
  bool _ratingInitialized = false;
  late final TextEditingController _notesController = TextEditingController(
    text: widget.library.title(widget.id)?['Notes'] as String? ?? '',
  );
  final FocusNode _notesFocus = FocusNode();
  late final TextEditingController _ratingController = TextEditingController(
    text: () {
      final t = widget.library.title(widget.id);
      final r = t == null ? null : widget.library.titleRating(t);
      return r == null ? '' : formatRating(r);
    }(),
  );
  final FocusNode _ratingFocus = FocusNode();
  Timer? _notesDebounce;
  bool _notesDirty = false;
  MobileLibrary get library => widget.library;

  @override
  void initState() {
    super.initState();
    _notesFocus.addListener(_onNotesFocus);
    _ratingFocus.addListener(_onRatingFocus);
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(refreshShikimoriTitles(library, onlyId: widget.id));
    }
  }

  void _syncRatingDraftFromLibrary(Fields title) {
    _draftRating = library.titleRating(title);
    _draftCriteria = Map<String, double>.of(library.titleRatingCriteria(title));
    _ratingDirty = false;
    _ratingInitialized = true;
    if (!_ratingFocus.hasFocus) {
      final nextText = _draftRating == null ? '' : formatRating(_draftRating!);
      if (_ratingController.text != nextText) {
        _ratingController.text = nextText;
      }
    }
  }

  void _onNotesFocus() {
    if (!_notesFocus.hasFocus) _commitNotes();
  }

  void _onRatingFocus() {
    if (!_ratingFocus.hasFocus) _commitRatingText();
  }

  void _onRatingTextChanged(String raw) {
    final trimmed = raw.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) {
      setState(() {
        _draftRating = null;
        _ratingDirty = true;
      });
      return;
    }
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed.isNaN || !parsed.isFinite) {
      if (!_ratingDirty) setState(() => _ratingDirty = true);
      return;
    }
    final clamped = (parsed.clamp(0.0, 10.0) * 10).round() / 10.0;
    setState(() {
      _draftRating = clamped;
      _ratingDirty = true;
    });
  }

  void _commitRatingText() {
    final raw = _ratingController.text.trim().replaceAll(',', '.');
    if (raw.isEmpty) {
      if (_draftRating != null || !_ratingDirty) {
        setState(() {
          _draftRating = null;
          _ratingDirty = true;
        });
      }
      return;
    }
    final parsed = double.tryParse(raw);
    if (parsed == null || parsed.isNaN || !parsed.isFinite) {
      _ratingController.text = _draftRating == null
          ? ''
          : formatRating(_draftRating!);
      return;
    }
    final clamped = (parsed.clamp(0.0, 10.0) * 10).round() / 10.0;
    _ratingController.text = formatRating(clamped);
    if (_draftRating != clamped) {
      setState(() {
        _draftRating = clamped;
        _ratingDirty = true;
      });
    }
  }

  void _saveRatingDraft(BuildContext context) {
    _commitRatingText();
    library.saveTitleRating(
      widget.id,
      rating: _draftRating,
      criteria: _draftCriteria,
    );
    setState(() => _ratingDirty = false);
    showTopToast(context, tr('Оценка сохранена.'));
  }

  void _discardRatingDraft(Fields title) {
    _ratingFocus.unfocus();
    setState(() => _syncRatingDraftFromLibrary(title));
  }

  void _onNotesChanged(String _) {
    final wasDirty = _notesDirty;
    _notesDirty = true;
    if (!wasDirty && mounted) setState(() {});
    _notesDebounce?.cancel();
    _notesDebounce = Timer(const Duration(milliseconds: 450), _commitNotes);
  }

  void _commitNotes({bool showToast = false, BuildContext? toastContext}) {
    _notesDebounce?.cancel();
    if (!_notesDirty && !showToast) return;
    if (mounted) {
      setState(() => _notesDirty = false);
    } else {
      _notesDirty = false;
    }
    final current = (library.title(widget.id)?['Notes'] as String? ?? '')
        .trim();
    final next = _notesController.text.trim();
    if (next != current) {
      library.setTitleNotes(widget.id, next.isEmpty ? null : next);
    }
    if (showToast && toastContext != null && toastContext.mounted) {
      showTopToast(toastContext, tr('Заметки сохранены.'));
    }
  }

  @override
  void dispose() {
    _notesDebounce?.cancel();
    _notesFocus.removeListener(_onNotesFocus);
    _notesFocus.dispose();
    _notesController.dispose();
    _ratingFocus.removeListener(_onRatingFocus);
    _ratingFocus.dispose();
    _ratingController.dispose();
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
            header: (scrolled) =>
                LettSubpageHeader(title: tr('Тайтл'), scrolled: scrolled),
            body: Center(
              child: Text(
                tr('Тайтл удалён из очереди.'),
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
      if (!_ratingInitialized || !_ratingDirty) {
        _syncRatingDraftFromLibrary(title);
      }
      final currentRating = _draftRating;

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

      final desktop = DesktopScope.isDesktop(context);
      return Scaffold(
        body: ScrolledHeaderColumn(
          header: (scrolled) => LettSubpageHeader(
            title: (title['Kind'] as String?)?.isNotEmpty == true
                ? tr(title['Kind'] as String)
                : tr('Тайтл'),
            scrolled: scrolled,
            actions: [
              PressScale(
                child: IconButton(
                  tooltip: tr('Редактировать тайтл'),
                  color: lt.ink,
                  onPressed: () => showEditTitleSheet(context, library, title),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
              if (desktop)
                Builder(
                  builder: (moreCtx) => PressScale(
                    child: IconButton(
                      tooltip: tr('Действия с тайтлом'),
                      color: lt.ink,
                      icon: const Icon(Icons.more_vert_rounded),
                      onPressed: () async {
                        final box = moreCtx.findRenderObject() as RenderBox?;
                        final pos = box != null
                            ? box.localToGlobal(Offset(0, box.size.height + 6))
                            : Offset.zero;
                        final picked = await showDesktopContextMenu<String>(
                          context,
                          pos,
                          [
                            DesktopMenuAction(
                              value: 'edit',
                              label: tr('Редактировать тайтл'),
                              icon: Icons.edit_outlined,
                            ),
                            DesktopMenuAction(
                              value: 'sequel',
                              label: tr('Дата продолжения'),
                              icon: Icons.notifications_active_outlined,
                            ),
                            if (video) ...[
                              DesktopMenuAction(
                                value: 'catalog',
                                label: tr('Найти в каталоге'),
                                icon: Icons.search_rounded,
                                dividerBefore: true,
                              ),
                              DesktopMenuAction(
                                value: 'manual',
                                label: tr('Сезоны вручную'),
                                icon: Icons.playlist_add_rounded,
                              ),
                            ],
                            DesktopMenuAction(
                              value: 'delete',
                              label: tr('Удалить из очереди'),
                              icon: Icons.delete_outline_rounded,
                              destructive: true,
                              dividerBefore: true,
                            ),
                          ],
                        );
                        if (picked != null && mounted) {
                          await _edit(title, picked);
                        }
                      },
                    ),
                  ),
                )
              else
                PopupMenuButton<String>(
                  iconColor: lt.ink,
                  onSelected: (action) => _edit(title, action),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'edit',
                      child: Text(tr('Редактировать тайтл')),
                    ),
                    PopupMenuItem(
                      value: 'sequel',
                      child: Text(tr('Дата продолжения')),
                    ),
                    if (video) ...[
                      PopupMenuItem(
                        value: 'catalog',
                        child: Text(tr('Найти в каталоге')),
                      ),
                      PopupMenuItem(
                        value: 'manual',
                        child: Text(tr('Сезоны вручную')),
                      ),
                    ],
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(tr('Удалить из очереди')),
                    ),
                  ],
                ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final wide = desktop && constraints.maxWidth >= 820;

              final statusChips = video
                  ? Wrap(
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
                                onTap: () {
                                  LettHaptics.tap();
                                  library.setStatus(widget.id, entry.key);
                                },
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
                                    tr(entry.value),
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
                    )
                  : const SizedBox.shrink();

              // Кнопка подборки есть всегда, поэтому строка ссылок не пустая.
              const hasLinks = true;
              final collectionName =
                  (title['Collection'] as String? ?? '').trim();

              final linksWrap = Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  PressScale(
                    child: TextButton.icon(
                      key: const ValueKey('title-collection-button'),
                      icon: Icon(
                        collectionName.isEmpty
                            ? Icons.create_new_folder_outlined
                            : Icons.folder_outlined,
                        size: 18,
                      ),
                      label: Text(
                        collectionName.isEmpty
                            ? tr('В подборку…')
                            : collectionName,
                      ),
                      onPressed: () =>
                          showTitleCollectionPicker(context, library, title),
                    ),
                  ),
                  if (link is String && link.isNotEmpty)
                    PressScale(
                      child: TextButton.icon(
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: Text(tr('Открыть ссылку')),
                        onPressed: () => _launch(link),
                      ),
                    ),
                  if (title['CatalogUrl'] is String &&
                      (title['CatalogUrl'] as String).isNotEmpty)
                    PressScale(
                      child: TextButton(
                        onPressed: () =>
                            _launch(title['CatalogUrl'] as String),
                        child: Text(
                          catalogPageLabel(title['CatalogUrl'] as String),
                        ),
                      ),
                    ),
                ],
              );

              final heroCard = Card(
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
                        width: wide ? 88 : 76,
                        height: wide ? 124 : 108,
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
                                    if (title['Kind'] case final String kind
                                        when kind.isNotEmpty)
                                      tr(kind),
                                    if (title['WatchedDate'] is String &&
                                        (title['WatchedDate'] as String)
                                            .trim()
                                            .isNotEmpty)
                                      trWatchedDateBadge(
                                        (title['WatchedDate'] as String).trim(),
                                      ),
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
                                  trCountOf(seenCount, requiredCount),
                                  style: TextStyle(color: lt.dim, fontSize: 12),
                                ),
                              ],
                              if (releaseSummary != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  releaseSummary,
                                  style: TextStyle(color: lt.dim, fontSize: 12),
                                ),
                              ],
                            ],
                            if (wide && (video || hasLinks)) ...[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (video) statusChips,
                                  if (hasLinks) linksWrap,
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );

              final criteria = _draftCriteria;
              final criteriaAvg = MobileLibrary.averageRatingCriteria(criteria);

              final ratingCard = Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: lt.edge),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.star_rounded,
                            size: 20,
                            color: currentRating != null ? lt.accent : lt.dim,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 2,
                              children: [
                                Text(
                                  tr('Оценка'),
                                  style: TextStyle(
                                    color: lt.ink,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  currentRating != null
                                      ? '★ ${formatRating(currentRating)} / 10'
                                      : tr('Не оценено'),
                                  style: TextStyle(
                                    color: currentRating != null
                                        ? lt.accent
                                        : lt.dim,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 72,
                            child: TextField(
                              controller: _ratingController,
                              focusNode: _ratingFocus,
                              textAlign: TextAlign.center,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              onChanged: _onRatingTextChanged,
                              onSubmitted: (_) => _commitRatingText(),
                              style: TextStyle(
                                color: lt.ink,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: '0.0–10',
                                fillColor: lt.raised,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                              ),
                            ),
                          ),
                          if (currentRating != null || criteria.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            IconButton(
                              tooltip: tr('Убрать оценку'),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => setState(() {
                                _draftRating = null;
                                _draftCriteria.clear();
                                _ratingController.clear();
                                _ratingDirty = true;
                              }),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: lt.dim,
                              ),
                            ),
                          ],
                        ],
                      ),
                      Slider(
                        value: currentRating ?? 0,
                        min: 0,
                        max: 10,
                        divisions: 100,
                        label: formatRating(currentRating ?? 0),
                        onChanged: (v) => setState(() {
                          final nextVal = (v * 10).round() / 10.0;
                          _draftRating = nextVal;
                          _ratingController.text = formatRating(nextVal);
                          _ratingDirty = true;
                        }),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(
                          () => _ratingCriteriaExpanded =
                              !_ratingCriteriaExpanded,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  criteria.isEmpty
                                      ? tr('Оценка по 5 критериям')
                                      : trCriteriaHeader(
                                          criteria.length,
                                          kRatingCriteria.length,
                                        ),
                                  style: TextStyle(
                                    color: lt.dim,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Icon(
                                _ratingCriteriaExpanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 18,
                                color: lt.dim,
                              ),
                            ],
                          ),
                        ),
                      ),
                      _HeightProbe(
                        sink: _ratingCriteriaHeight,
                        child: AnimatedSize(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          child: !_ratingCriteriaExpanded
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Divider(height: 12, color: lt.edge),
                                      for (final c in kRatingCriteria)
                                        Builder(
                                          builder: (context) {
                                            final val = criteria[c.key];
                                            return Row(
                                              children: [
                                                SizedBox(
                                                  width: 74,
                                                  child: Text(
                                                    tr(c.label),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      color: lt.dim,
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w500,
                                                    ),
                                                  ),
                                                ),
                                                Expanded(
                                                  child: SliderTheme(
                                                    data: SliderTheme.of(context)
                                                        .copyWith(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 4,
                                                              ),
                                                        ),
                                                    child: Slider(
                                                      value: val ?? 0,
                                                      min: 0,
                                                      max: 10,
                                                      divisions: 100,
                                                      label: formatRating(val ?? 0),
                                                      onChanged: (v) => setState(() {
                                                        final rounded =
                                                            (v * 10).round() / 10.0;
                                                        _draftCriteria[c.key] =
                                                            rounded;
                                                        final avg =
                                                            MobileLibrary.averageRatingCriteria(
                                                              _draftCriteria,
                                                            );
                                                        _draftRating = avg;
                                                        _ratingController.text =
                                                            avg == null
                                                            ? ''
                                                            : formatRating(avg);
                                                        _ratingDirty = true;
                                                      }),
                                                    ),
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 30,
                                                  child: Text(
                                                    val != null
                                                        ? formatRating(val)
                                                        : '—',
                                                    textAlign: TextAlign.right,
                                                    style: TextStyle(
                                                      color: val != null
                                                          ? lt.ink
                                                          : lt.quiet,
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w600,
                                                      fontFeatures: const [
                                                        FontFeature
                                                            .tabularFigures(),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 24,
                                                  child: val != null
                                                      ? IconButton(
                                                          tooltip: tr('Сбросить'),
                                                          visualDensity:
                                                              VisualDensity
                                                                  .compact,
                                                          padding:
                                                              EdgeInsets.zero,
                                                          iconSize: 15,
                                                          onPressed: () =>
                                                              setState(() {
                                                                _draftCriteria
                                                                    .remove(
                                                                      c.key,
                                                                    );
                                                                if (_draftCriteria
                                                                    .isNotEmpty) {
                                                                  final avg =
                                                                      MobileLibrary.averageRatingCriteria(
                                                                        _draftCriteria,
                                                                      );
                                                                  _draftRating =
                                                                      avg;
                                                                  _ratingController
                                                                          .text =
                                                                      avg == null
                                                                      ? ''
                                                                      : formatRating(
                                                                          avg,
                                                                        );
                                                                }
                                                                _ratingDirty =
                                                                    true;
                                                              }),
                                                          icon: Icon(
                                                            Icons.close_rounded,
                                                            color: lt.dim,
                                                          ),
                                                        )
                                                      : null,
                                                ),
                                              ],
                                            );
                                          },
                                        ),
                                      if (criteriaAvg != null)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 4,
                                            left: 2,
                                          ),
                                          child: Text(
                                            trCriteriaAverage(
                                              criteria.length,
                                              formatRating(criteriaAvg),
                                            ),
                                            style: TextStyle(
                                              color: lt.accent,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                        ),
                      ),
                      if (_ratingDirty) ...[
                        Divider(height: 14, color: lt.edge),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        color: lt.accent,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      tr('Изменено'),
                                      style: TextStyle(
                                        color: lt.dim,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(0, 32),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                      ),
                                      onPressed: () =>
                                          _discardRatingDraft(title),
                                      child: Text(tr('Отменить')),
                                    ),
                                    PressScale(
                                      child: FilledButton(
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size(0, 32),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 6,
                                          ),
                                        ),
                                        onPressed: () =>
                                            _saveRatingDraft(context),
                                        child: Text(tr('Сохранить')),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );

              final sequelCard = PressScale(
                downScale: 0.99,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(color: lt.edge),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => showSequelDateDialog(context, library, title),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.notifications_active_outlined,
                            color: sequelDate != null ? lt.accent : lt.dim,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  sequelDate != null
                                      ? trSequelHeader(
                                          formatShortDate(sequelDate),
                                        )
                                      : tr('Продолжение будет'),
                                  style: TextStyle(
                                    color: lt.ink,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  sequelDate != null
                                      ? sequelCountdownLabel(sequelDate)
                                      : tr('Напомнить за 3 дня до выхода'),
                                  style: TextStyle(
                                    color: sequelDate != null
                                        ? lt.accent
                                        : lt.dim,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: lt.quiet),
                        ],
                      ),
                    ),
                  ),
                ),
              );

              final notesCard = Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: lt.edge),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tr('Заметки'),
                              style: TextStyle(
                                color: lt.ink,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (_notesDirty)
                            TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 28),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 2,
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () => _commitNotes(
                                showToast: true,
                                toastContext: context,
                              ),
                              child: Text(tr('Сохранить')),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _notesController,
                        focusNode: _notesFocus,
                        onChanged: _onNotesChanged,
                        onEditingComplete: _commitNotes,
                        minLines: wide ? 4 : 2,
                        maxLines: wide ? 7 : 5,
                        maxLength: 4000,
                        decoration: InputDecoration(
                          hintText: tr('Заметки к тайтлу…'),
                          fillColor: lt.raised,
                          counterText: '',
                        ),
                      ),
                    ],
                  ),
                ),
              );

              final episodesBody = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Эпизоды'),
                    style: TextStyle(
                      color: lt.ink,
                      fontSize: wide ? 15 : 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (picked == null) ...[
                    Text(
                      tr('Привяжи каталог или задай количество серий.'),
                      style: TextStyle(color: lt.dim),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        PressScale(
                          child: FilledButton.tonal(
                            onPressed: () => _edit(title, 'catalog'),
                            child: Text(tr('Найти в каталоге')),
                          ),
                        ),
                        PressScale(
                          child: TextButton(
                            onPressed: () => _edit(title, 'manual'),
                            child: Text(tr('Сезоны вручную')),
                          ),
                        ),
                      ],
                    ),
                  ] else if (desktop && season != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        tr('Сезон'),
                        style: TextStyle(
                          color: lt.dim,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    LettFrostedDropdown<int>(
                      label: tr('Сезон'),
                      expanded: true,
                      maxMenuWidth: 520,
                      selectedValue: season,
                      selectedLabel: library.seasonLabel(title, season),
                      options: [
                        for (final item in seasons)
                          LettDropdownOption(
                            value: item,
                            label: library.seasonLabel(title, item),
                          ),
                      ],
                      onSelected: (value) => setState(() {
                        selectedSeason = value;
                        selectedEpisode = null;
                      }),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        tr('Серия'),
                        style: TextStyle(
                          color: lt.dim,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    LettFrostedDropdown<String>(
                      label: tr('Серия'),
                      expanded: true,
                      maxMenuWidth: 520,
                      selectedValue: picked['Key'] as String,
                      selectedLabel: [
                        episodeLabel(picked),
                        picked['Name'],
                      ].whereType<String>().join(' · '),
                      options: [
                        for (final item in available)
                          LettDropdownOption(
                            value: item['Key'] as String,
                            label: [
                              episodeLabel(item),
                              item['Name'],
                            ].whereType<String>().join(' · '),
                          ),
                      ],
                      onSelected: (value) =>
                          setState(() => selectedEpisode = value),
                    ),
                    const SizedBox(height: 12),
                    PressScale(
                      child: FilledButton.icon(
                        onPressed: () {
                          final seen = library.watched(
                            widget.id,
                            picked['Key'],
                          );
                          if (seen) {
                            LettHaptics.tap();
                          } else {
                            LettHaptics.doubleTap();
                          }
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
                                ? tr('Отметка снята.')
                                : trMarkedToast(episodeLabel(picked)),
                          );
                        },
                        icon: const Icon(Icons.check_rounded),
                        label: Text(
                          library.watched(widget.id, picked['Key'])
                              ? tr('Снять отметку')
                              : tr('Серия просмотрена'),
                        ),
                      ),
                    ),
                  ],
                ],
              );

              final episodesSection = wide
                  ? Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(color: lt.edge),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: episodesBody,
                      ),
                    )
                  : episodesBody;

              return ListView(
                padding: desktop
                    ? const EdgeInsets.fromLTRB(16, 6, 24, 28)
                    : EdgeInsets.fromLTRB(
                        kPageGutter,
                        10 + HeaderInset.of(context),
                        kPageGutter,
                        28 + MediaQuery.paddingOf(context).bottom,
                      ),
                children: [
                  heroCard,
                  const SizedBox(height: 14),
                  if (wide) ...[
                    // Карточки одной высоты, но раскрытые критерии
                    // оценки удлиняют только её саму.
                    _BaseHeightPair(
                      excluded: _ratingCriteriaHeight,
                      gap: 14,
                      leading: ratingCard,
                      trailing: sequelCard,
                    ),
                    const SizedBox(height: 14),
                    if (video)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: episodesSection),
                          const SizedBox(width: 14),
                          Expanded(child: notesCard),
                        ],
                      )
                    else
                      notesCard,
                  ] else ...[
                    if (video) ...[statusChips, const SizedBox(height: 14)],
                    ratingCard,
                    const SizedBox(height: 14),
                    sequelCard,
                    const SizedBox(height: 14),
                    notesCard,
                    if (video) ...[const SizedBox(height: 18), episodesSection],
                    if (hasLinks) ...[const SizedBox(height: 12), linksWrap],
                  ],
                ],
              );
            },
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
        showTopToast(context, tr('Не удалось открыть ссылку.'), error: true);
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
          showTopToast(context, tr('Список серий обновлён.'));
        }
      case 'edit':
        await showEditTitleSheet(context, library, title);
      case 'sequel':
        await showSequelDateDialog(context, library, title);
      case 'manual':
        final result = await showDialog<({List<int> counts, int minutes})>(
          context: context,
          builder: (_) => const _ManualSeasonsDialog(),
        );
        if (result == null || !mounted) return;
        final episodes = <Fields>[
          for (var index = 0; index < result.counts.length; index++)
            for (var number = 1; number <= result.counts[index]; number++)
              {
                'Key': 'manual:${index + 1}:$number',
                'Season': index + 1,
                'Number': number,
                'Name': null,
                'Date': null,
                'Minutes': result.minutes,
              },
        ];
        library.replaceTitle({
          ...title,
          'Episodes': episodes,
          'WatchParts': const <Fields>[],
          'ManualEpisodes': true,
        }, matchEpisodes: true);
        showTopToast(context, tr('Сезоны сохранены.'));
      case 'delete':
        final confirm = await showConfirmDialog(
          context,
          title: trDeleteTitleConfirm('${title['Name']}'),
          confirmLabel: tr('Удалить'),
          destructive: true,
        );
        if (!confirm || !mounted) return;
        library.removeTitle(widget.id);
        showTopToast(context, tr('Тайтл удалён из очереди.'));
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
  final TextEditingController _minutesController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    _minutesController.dispose();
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
        () => _error = tr('Укажи от 1 до 1000 серий на сезон и до 5000 всего.'),
      );
      return;
    }
    final rawMinutes = _minutesController.text.trim();
    var minutes = 0;
    if (rawMinutes.isNotEmpty) {
      final parsed = int.tryParse(rawMinutes);
      if (parsed == null || parsed < 0 || parsed > 600) {
        setState(() => _error = tr('Укажи от 0 до 600 минут на серию.'));
        return;
      }
      minutes = parsed;
    }
    Navigator.of(context).pop((counts: counts, minutes: minutes));
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return AlertDialog(
      backgroundColor: lt.surface,
      title: Text(tr('Сезоны вручную'), style: TextStyle(color: lt.ink)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                tr('Количество серий в каждом сезоне через запятую, например 12, 24.'),
                style: TextStyle(color: lt.dim, fontSize: 13),
              ),
            ),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.text,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: tr('Серии по сезонам'),
                fillColor: lt.raised,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _minutesController,
              keyboardType: TextInputType.number,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: tr('Минут на серию (необязательно)'),
                hintText: tr('Например 24'),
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
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Отмена')),
        ),
        PressScale(
          child: FilledButton(
            onPressed: _save,
            child: Text(tr('Сохранить')),
          ),
        ),
      ],
    );
  }
}

Widget _heading(BuildContext context, String name, String caption) {
  final lt = context.lt;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        name,
        style: TextStyle(
          color: lt.ink,
          fontSize: 27,
          height: 1.12,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 5),
      Text(caption, style: TextStyle(color: lt.dim, fontSize: 13)),
    ],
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
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                count,
                maxLines: 1,
                style: TextStyle(
                  color: lt.ink,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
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
        title: Text(tr('Подключить мост?')),
        content: Text(offer.server.toString()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Подключить')),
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
        title: Text(tr('Подключить по коду')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: server,
                onChanged: (value) => server = value,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: tr('Адрес сервера')),
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (value) => code = value,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 6,
                decoration: InputDecoration(labelText: tr('Код с ПК')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, (server, code)),
            child: Text(tr('Подключить')),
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
        showTopToast(context, tr('Синхронизировано.'));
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
          LettSubpageHeader(title: tr('Мост LettList'), scrolled: scrolled),
      body: Builder(
        builder: (context) => ListenableBuilder(
          listenable: widget.library,
          builder: (context, _) {
            final lt = context.lt;
            final library = widget.library;
            return ListView(
              padding: EdgeInsets.fromLTRB(
                kPageGutter,
                12 + HeaderInset.of(context),
                kPageGutter,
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
                  tr('Подключись по QR-коду, коду с ПК или введи адрес и ключ моста.'),
                  style: TextStyle(color: lt.dim),
                ),
                const SizedBox(height: 13),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: pairing || library.busy ? null : _scanQr,
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: Text(tr('Сканировать QR-код')),
                    ),
                    OutlinedButton.icon(
                      onPressed: pairing || library.busy ? null : _enterCode,
                      icon: const Icon(Icons.pin_outlined),
                      label: Text(tr('Подключить по коду')),
                    ),
                    OutlinedButton.icon(
                      onPressed: pairing || library.busy
                          ? null
                          : () => openLettHubPage(context, library),
                      icon: const Icon(Icons.hub_outlined),
                      label: Text(tr('Войти через LettID')),
                    ),
                  ],
                ),
                const SizedBox(height: 13),
                TextField(
                  controller: address,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tr('Адрес моста'),
                    hintText: 'http://192.168.1.20:4535',
                  ),
                ),
                const SizedBox(height: 9),
                TextField(
                  controller: remoteAddress,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tr('Удалённый адрес (необязательно)'),
                  ),
                ),
                const SizedBox(height: 9),
                TextField(
                  controller: key,
                  obscureText: hidden,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: tr('Ключ моста'),
                    suffixIcon: IconButton(
                      tooltip: hidden ? tr('Показать ключ') : tr('Скрыть ключ'),
                      onPressed: () => setState(() => hidden = !hidden),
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
                    onPressed: library.busy || pairing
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
                                showTopToast(context, tr('Синхронизировано.'));
                              }
                            } on FormatException catch (error) {
                              if (mounted) {
                                setState(() => formError = error.message);
                              }
                            }
                          },
                    icon: const Icon(Icons.sync_rounded),
                    label: Text(
                      library.connected ? tr('Синхронизировать') : tr('Подключить'),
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
                      trSyncAtDate(formatDate(date)),
                      style: TextStyle(color: lt.dim),
                    ),
                  ),
                if (library.connected && !pairing) ...[
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () {
                      unawaited(library.disconnect());
                      key.clear();
                      address.clear();
                      remoteAddress.clear();
                      showTopToast(context, tr('Мост отключён.'));
                    },
                    child: Text(tr('Отключить мост')),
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

bool _isTaskCoverUrl(String value) {
  final trimmed = value.trim();
  if (LocalImageStore.isLocalUri(trimmed)) return true;
  final url = Uri.tryParse(trimmed);
  return url != null &&
      (url.scheme == 'https' || url.scheme == 'http') &&
      url.host.isNotEmpty;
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
  late final cover = TextEditingController(
    text: widget.task?['CoverUrl'] as String?,
  );
  late DateTime? due = (widget.task?['Due'] as int? ?? 0) == 0
      ? null
      : fromTicks(widget.task!['Due'] as int);
  String? error;

  @override
  void dispose() {
    name.dispose();
    cover.dispose();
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
          onTap: onTap,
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

  Future<void> _pickBannerFile() async {
    final bytes = await LocalImageStore.pickImageBytes();
    if (bytes == null || !mounted) return;
    final savedUri = await LocalImageStore.saveBytes(bytes, bucket: 'banners');
    if (!mounted) return;
    if (savedUri == null) {
      setState(
        () => error = tr('Поддерживаются PNG, JPEG, WebP или BMP до 10 МБ.'),
      );
      return;
    }
    cover.text = savedUri;
    setState(() => error = null);
  }

  Future<void> _pasteBannerClipboard() async {
    final bytes = await LocalImageStore.readClipboardImageBytes();
    if (bytes != null) {
      final savedUri = await LocalImageStore.saveBytes(bytes, bucket: 'banners');
      if (!mounted) return;
      if (savedUri != null) {
        cover.text = savedUri;
        setState(() => error = null);
        return;
      }
    }
    final clip = await Clipboard.getData('text/plain');
    final text = clip?.text?.trim() ?? '';
    if (!mounted) return;
    if (_isTaskCoverUrl(text)) {
      cover.text = text;
      setState(() => error = null);
      return;
    }
    setState(() => error = tr('В буфере нет изображения или ссылки http(s)://.'));
  }

  void _save() {
    if (name.text.trim().isEmpty) {
      setState(() => error = tr('Введите название дела.'));
      return;
    }
    final coverUrl = cover.text.trim();
    if (coverUrl.isNotEmpty && !_isTaskCoverUrl(coverUrl)) {
      setState(() {
        error = tr('Введите ссылку на изображение с https:// или http://.');
      });
      return;
    }
    final task = <String, dynamic>{
      ...?widget.task,
      'Id': widget.task?['Id'] ?? id(),
      'Name': name.text.trim(),
      'Done': widget.task?['Done'] ?? false,
      'Due': due == null ? 0 : ticks(due!),
      'FocusMinutes': widget.task?['FocusMinutes'] ?? 25,
      if (coverUrl.isNotEmpty) 'CoverUrl': coverUrl,
    };
    if (coverUrl.isEmpty) task.remove('CoverUrl');
    Navigator.pop(context, task);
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
    counterText: '',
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
    final coverUrl = cover.text.trim();
    final hasValidBanner = coverUrl.isNotEmpty && _isTaskCoverUrl(coverUrl);
    return CoverPasteShortcut(
      enabled: desktop,
      coverController: cover,
      onPaste: _pasteBannerClipboard,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          desktop ? 24 : kPageGutter,
          desktop ? 20 : 14,
          desktop ? 24 : kPageGutter,
          18 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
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
                      widget.task == null ? tr('Новое дело') : tr('Изменить дело'),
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
              if (desktop) ...[
                _fieldLabel(lt, tr('Название')),
                TextField(
                  controller: name,
                  maxLength: 256,
                  decoration: _compactInput(lt, tr('Что нужно сделать?')),
                ),
              ] else
                TextField(
                  controller: name,
                  maxLength: 256,
                  decoration: InputDecoration(
                    labelText: tr('Название'),
                    fillColor: lt.raised,
                  ),
                ),
              const SizedBox(height: 12),
              if (hasValidBanner) ...[
                TaskBannerImage(
                  url: coverUrl,
                  height: 88,
                  topRadius: 14,
                  bottomRadius: 14,
                  fadeIntoSurface: false,
                ),
                const SizedBox(height: 10),
              ],
              if (desktop) ...[
                _fieldLabel(lt, tr('Баннер')),
                TextField(
                  controller: cover,
                  keyboardType: TextInputType.url,
                  maxLength: 2048,
                  onChanged: (_) => setState(() => error = null),
                  style: TextStyle(color: lt.ink, fontSize: 13),
                  decoration: _compactInput(
                    lt,
                    tr('Ссылка на обложку (необязательно)'),
                  ),
                ),
              ] else
                TextField(
                  controller: cover,
                  keyboardType: TextInputType.url,
                  maxLength: 2048,
                  onChanged: (_) => setState(() => error = null),
                  decoration: InputDecoration(
                    labelText: tr('Ссылка на обложку (необязательно)'),
                    hintText: 'https://example.com/image.jpg',
                    counterText: '',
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
                      onPressed: _pickBannerFile,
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
                        onPressed: _pasteBannerClipboard,
                        child: Text(tr('Вставить')),
                      ),
                    ),
                  if (coverUrl.isNotEmpty)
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
                          cover.clear();
                          setState(() => error = null);
                        },
                        child: Text(tr('Убрать')),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.notifications_outlined,
                  color: due != null ? lt.accent : lt.dim,
                ),
                title: Text(
                  due == null ? tr('Назначить напоминание') : formatDate(due!),
                  style: TextStyle(color: lt.ink, fontWeight: FontWeight.w600),
                ),
                onTap: _pickDate,
                trailing: due == null
                    ? null
                    : IconButton(
                        tooltip: tr('Очистить напоминание'),
                        onPressed: () => setState(() => due = null),
                        icon: Icon(Icons.close_rounded, color: lt.dim),
                      ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _presetChip(
                    context,
                    tr('Через час'),
                    () => setState(
                      () => due = DateTime.now().add(const Duration(hours: 1)),
                    ),
                  ),
                  _presetChip(context, tr('Завтра в 09:00'), () {
                    final now = DateTime.now();
                    setState(
                      () => due = DateTime(now.year, now.month, now.day + 1, 9),
                    );
                  }),
                  _presetChip(
                    context,
                    tr('Без напоминания'),
                    () => setState(() => due = null),
                  ),
                ],
              ),
              if (error case final err?) ...[
                const SizedBox(height: 8),
                Text(err, style: TextStyle(color: lt.error)),
              ],
              const SizedBox(height: 16),
              if (desktop)
                Row(
                  children: [
                    if (widget.task != null)
                      TextButton(
                        onPressed: () => Navigator.pop(
                          context,
                          <String, dynamic>{'removed': true},
                        ),
                        child: Text(
                          tr('Удалить'),
                          style: TextStyle(color: lt.error),
                        ),
                      ),
                    const Spacer(),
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
                )
              else ...[
                PressScale(
                  child: FilledButton(
                    onPressed: _save,
                    child: Text(tr('Сохранить')),
                  ),
                ),
                if (widget.task != null)
                  TextButton(
                    onPressed: () => Navigator.pop(
                      context,
                      <String, dynamic>{'removed': true},
                    ),
                    child: Text(
                      tr('Удалить дело'),
                      style: TextStyle(color: lt.error),
                    ),
                  ),
              ],
            ],
          ),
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

/// Оценка прямо в панели «Продолжить»: 10 звёзд, повторное нажатие сбрасывает.
class _ContinueRatingRow extends StatelessWidget {
  const _ContinueRatingRow({required this.library, required this.title});

  final MobileLibrary library;
  final Fields title;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final id = title['Id'] as String;
    final rating = library.titleRating(title);
    final filled = rating == null ? 0 : rating.round();
    return Row(
      children: [
        Text(
          tr('Оценка'),
          style: TextStyle(
            color: lt.dim,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 1; i <= 10; i++)
                  InkResponse(
                    key: ValueKey('continue-star-$i'),
                    radius: 16,
                    onTap: () {
                      LettHaptics.tap();
                      library.setTitleRating(
                        id,
                        rating != null && rating.round() == i
                            ? null
                            : i.toDouble(),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 1.5,
                        vertical: 3,
                      ),
                      child: Icon(
                        i <= filled
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        size: 21,
                        color: i <= filled ? lt.accent : lt.quiet,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          rating != null ? '${formatRating(rating)} / 10' : tr('Не оценено'),
          style: TextStyle(
            color: rating != null ? lt.accent : lt.dim,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

String trDeleteSubtaskConfirm(String name) => switch (LettL10n.lang) {
  'en' => 'Delete “$name” and its nested items?',
  'uk' => 'Видалити «$name» разом із вкладеними пунктами?',
  _ => 'Удалить «$name» вместе с вложенными пунктами?',
};

/// Запоминает высоту своего содержимого при каждой раскладке.
class _HeightSink {
  double height = 0;
}

class _HeightProbe extends SingleChildRenderObjectWidget {
  const _HeightProbe({required this.sink, super.child});

  final _HeightSink sink;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeightProbe(sink);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHeightProbe renderObject,
  ) {
    renderObject.sink = sink;
  }
}

class _RenderHeightProbe extends RenderProxyBox {
  _RenderHeightProbe(this.sink);

  _HeightSink sink;

  @override
  void performLayout() {
    super.performLayout();
    sink.height = size.height;
  }
}

/// Две колонки одинаковой ширины. Правая тянется до высоты левой без
/// учёта [excluded] — раскрывающейся части внутри левой, так что при
/// раскрытии растёт только левая карточка.
class _BaseHeightPair extends MultiChildRenderObjectWidget {
  _BaseHeightPair({
    required this.excluded,
    required Widget leading,
    required Widget trailing,
    this.gap = 0,
  }) : super(children: [leading, trailing]);

  final _HeightSink excluded;
  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBaseHeightPair(excluded, gap);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBaseHeightPair renderObject,
  ) {
    renderObject
      ..excluded = excluded
      ..gap = gap;
  }
}

class _BaseHeightPairData extends ContainerBoxParentData<RenderBox> {}

class _RenderBaseHeightPair extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BaseHeightPairData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BaseHeightPairData> {
  _RenderBaseHeightPair(this._excluded, this._gap);

  _HeightSink _excluded;
  set excluded(_HeightSink value) {
    if (identical(value, _excluded)) return;
    _excluded = value;
    markNeedsLayout();
  }

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BaseHeightPairData) {
      child.parentData = _BaseHeightPairData();
    }
  }

  @override
  void performLayout() {
    final leading = firstChild!;
    final trailing = childAfter(leading)!;
    final width = math.max(0.0, (constraints.maxWidth - _gap) / 2);
    leading.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
    final baseHeight = math.max(0.0, leading.size.height - _excluded.height);
    trailing.layout(
      BoxConstraints(minWidth: width, maxWidth: width, minHeight: baseHeight),
      parentUsesSize: true,
    );
    (leading.parentData! as _BaseHeightPairData).offset = Offset.zero;
    (trailing.parentData! as _BaseHeightPairData).offset = Offset(
      width + _gap,
      0,
    );
    size = constraints.constrain(
      Size(
        constraints.maxWidth,
        math.max(leading.size.height, trailing.size.height),
      ),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
