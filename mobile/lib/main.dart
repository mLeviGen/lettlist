import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';

const ground = Color(0xff141416);
const surface = Color(0xff202023);
const raised = Color(0xff2b2b30);
const silver = Color(0xffe6e5ec);
const dim = Color(0xffacabb5);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final path = await device.invokeMethod<String>('storage');
    if (path == null) throw StateError('Нет папки данных.');
    final library = MobileLibrary(File('$path/library.json'));
    await library.load();
    runApp(LettListApp(library: library));
  } catch (_) {
    runApp(
      MaterialApp(
        theme: _theme(),
        home: const Scaffold(
          body: SafeArea(
            child: Center(child: Text('Не удалось открыть список LettList.')),
          ),
        ),
      ),
    );
  }
}

ThemeData _theme() => ThemeData(
  useMaterial3: true,
  brightness: Brightness.dark,
  scaffoldBackgroundColor: ground,
  colorScheme: const ColorScheme.dark(
    primary: silver,
    onPrimary: ground,
    surface: surface,
    onSurface: silver,
    secondaryContainer: raised,
    onSecondaryContainer: silver,
    outline: Color(0xff54545b),
  ),
  cardTheme: CardThemeData(
    color: surface,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
  ),
  inputDecorationTheme: InputDecorationThemeData(
    filled: true,
    fillColor: surface,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    ),
  ),
  navigationBarTheme: const NavigationBarThemeData(
    backgroundColor: surface,
    indicatorColor: raised,
  ),
  appBarTheme: const AppBarTheme(
    backgroundColor: ground,
    surfaceTintColor: Colors.transparent,
  ),
);

class LettListApp extends StatelessWidget {
  const LettListApp({required this.library, super.key});
  final MobileLibrary library;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LettList',
    debugShowCheckedModeBanner: false,
    theme: _theme(),
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: LibraryScreen(library: library),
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
  MobileLibrary get library => widget.library;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    library.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      library.active(state == AppLifecycleState.resumed);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: const Text(
          'LettList',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Мост LettList',
            icon: Icon(
              library.connected
                  ? Icons.cloud_done_outlined
                  : Icons.cloud_outlined,
            ),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BridgePage(library: library),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (library.storageError case final error?)
              Padding(padding: const EdgeInsets.all(8), child: Text(error)),
            Expanded(
              child: switch (tab) {
                1 => _tasks(),
                2 => TimerScreen(library: library),
                3 => _stats(),
                _ => _queue(),
              },
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (value) => setState(() => tab = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            label: 'Очередь',
          ),
          NavigationDestination(icon: Icon(Icons.checklist), label: 'Дела'),
          NavigationDestination(
            icon: Icon(Icons.timer_outlined),
            label: 'Таймер',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart),
            label: 'Статистика',
          ),
        ],
      ),
    ),
  );

  Widget _queue() {
    final titles = library.titles;
    final videos = titles
        .where((title) => category(title) == 'Тайтлы')
        .toList();
    bool hasStatus(Fields title, String value) =>
        library.status(title['Id']) == value;
    final watching = videos
        .where((title) => hasStatus(title, 'watching'))
        .toList();
    final planned = videos.where((title) => hasStatus(title, 'planned')).length;
    final inSection = titles
        .where((title) => category(title) == section)
        .toList();
    final collections = inSection
        .map((title) => title['Collection'] as String?)
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toSet();
    final selectedGroup = collections.contains(collection) ? collection : null;
    final term = query.trim().toLowerCase();
    final shown = inSection
        .where(
          (title) =>
              (selectedGroup == null || title['Collection'] == selectedGroup) &&
              (filter == 'all' || hasStatus(title, filter)) &&
              ('${title['Name']} ${title['SourceUrl'] ?? ''}')
                  .toLowerCase()
                  .contains(term),
        )
        .toList();
    final lastOpened = <String, int>{};
    for (final event in library.history) {
      final id = event['TitleId'] as String;
      final at = event['At'] as int;
      lastOpened[id] = at > (lastOpened[id] ?? 0) ? at : lastOpened[id] ?? 0;
    }
    watching.sort(
      (a, b) => (lastOpened[b['Id']] ?? 0).compareTo(lastOpened[a['Id']] ?? 0),
    );
    final featured =
        watching.isNotEmpty &&
            section == 'Тайтлы' &&
            filter == 'all' &&
            term.isEmpty &&
            selectedGroup == null
        ? watching.first
        : null;

    return RefreshIndicator(
      onRefresh: library.sync,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(17, 7, 17, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _heading(
                          'Очередь просмотра',
                          '${watching.length} смотрю  ·  $planned в планах',
                        ),
                      ),
                      IconButton.filled(
                        tooltip: 'Добавить тайтл',
                        onPressed: _addTitle,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  if (featured != null) ...[
                    const SizedBox(height: 17),
                    _feature(featured),
                  ],
                  const SizedBox(height: 16),
                  TextFormField(
                    initialValue: query,
                    onChanged: (value) => setState(() => query = value),
                    decoration: const InputDecoration(
                      hintText: 'Найти в списке',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 7,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _choices(
                        'Раздел',
                        section,
                        const ['Тайтлы', 'Чтение', 'Ссылки'],
                        (value) => setState(() {
                          section = value;
                          filter = 'all';
                          collection = null;
                        }),
                      ),
                      if (collections.isNotEmpty)
                        _choices(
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
                  if (section == 'Тайтлы')
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final item in {'all': 'Все', ...statuses}.entries)
                          FilterChip(
                            label: Text(item.value),
                            selected: filter == item.key,
                            showCheckmark: false,
                            onSelected: (_) =>
                                setState(() => filter = item.key),
                          ),
                      ],
                    ),
                  if (titles.isEmpty) ...[
                    const SizedBox(height: 15),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(17),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Перенеси свою очередь с компьютера',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Укажи адрес и ключ моста или добавь первый тайтл.',
                              style: TextStyle(color: dim),
                            ),
                            const SizedBox(height: 9),
                            FilledButton.tonalIcon(
                              onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => BridgePage(library: library),
                                ),
                              ),
                              icon: const Icon(Icons.cloud_outlined),
                              label: const Text('Подключить мост'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ] else if (shown.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 19),
                      child: Text(
                        'В этом списке пока пусто.',
                        style: TextStyle(color: dim),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(11, 0, 11, 14),
            sliver: SliverList.builder(
              itemCount: shown.length,
              itemBuilder: (_, index) {
                final title = shown[index];
                final count = library.episodes(title).length;
                final progress = count == 0
                    ? statuses[library.status(title['Id'])]
                    : '${library.seen(title)} / $count';
                return ListTile(
                  leading: Cover(title: title),
                  onTap: () => _detail(title),
                  title: Text(
                    title['Name'],
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      title['Kind'],
                      title['Collection'] ?? title['Year'],
                    ].whereType<String>().join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: section == 'Тайтлы'
                      ? Text(
                          progress ?? '',
                          style: const TextStyle(fontSize: 11, color: dim),
                        )
                      : const Icon(Icons.chevron_right, size: 18),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _feature(Fields title) {
    final next = library.next(title);
    final episode = next == null ? null : episodeLabel(next);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Row(
          children: [
            Cover(title: title, width: 61, height: 85),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Продолжить просмотр',
                    style: TextStyle(fontSize: 12, color: dim),
                  ),
                  Text(
                    title['Name'],
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (episode != null)
                    Text(
                      episode,
                      style: const TextStyle(fontSize: 12, color: dim),
                    ),
                ],
              ),
            ),
            IconButton.filledTonal(
              tooltip: 'Продолжить',
              onPressed: () => _detail(title),
              icon: const Icon(Icons.play_arrow_rounded),
            ),
          ],
        ),
      ),
    );
  }

  void _detail(Fields title) {
    if (category(title) == 'Тайтлы') library.opened(title);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TitlePage(library: library, id: title['Id']),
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
    });
    _detail(title);
  }

  Widget _tasks() {
    final tasks = library.tasks;
    final active = tasks.where((task) => task['Done'] != true).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(17, 7, 17, 16),
      children: [
        Row(
          children: [
            Expanded(
              child: _heading(
                'Дела',
                '$active открыто  ·  ${tasks.length - active} выполнено',
              ),
            ),
            IconButton.filled(
              tooltip: 'Добавить дело',
              onPressed: () => _editTask(),
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (tasks.isEmpty)
          const Text(
            'Добавь первое дело и время напоминания.',
            style: TextStyle(color: dim),
          ),
        for (final task in tasks)
          Card(
            child: ListTile(
              onTap: () => _editTask(task),
              leading: Checkbox(
                value: task['Done'] == true,
                onChanged: (value) =>
                    library.putTask({...task, 'Done': value == true}),
              ),
              title: Text(task['Name']),
              subtitle: Text(
                (task['Due'] as int? ?? 0) == 0
                    ? '${task['FocusMinutes']} мин'
                    : '${formatDate(fromTicks(task['Due']))} · ${task['FocusMinutes']} мин',
              ),
              trailing: task['Done'] == true
                  ? null
                  : IconButton(
                      tooltip: 'Таймер для дела',
                      icon: const Icon(Icons.timer_outlined),
                      onPressed: () async {
                        if (library.focused &&
                            !await _confirm(
                              context,
                              'Заменить текущий таймер?',
                            )) {
                          return;
                        }
                        library.runTimer(
                          task: task['Id'],
                          minutes: task['FocusMinutes'],
                        );
                        if (mounted) setState(() => tab = 2);
                      },
                    ),
            ),
          ),
      ],
    );
  }

  Future<void> _editTask([Fields? task]) async {
    final edit = await showModalBottomSheet<Fields>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => TaskEditor(task: task),
    );
    if (edit == null || !mounted) return;
    if (edit['removed'] == true) {
      if (await _confirm(context, 'Удалить дело «${task!['Name']}»?')) {
        library.removeTask(task['Id']);
      }
      return;
    }
    if ((edit['Due'] as int?) != null && edit['Due'] != 0) await enableAlerts();
    library.putTask(edit);
  }

  Widget _stats() {
    final history = library.history
      ..sort((a, b) => (b['At'] as int).compareTo(a['At']));
    final marked = history
        .where((entry) => entry['Action'] == 'watched')
        .toList();
    final minutes = marked.fold<int>(
      0,
      (total, entry) => total + (entry['Minutes'] as int? ?? 0),
    );
    final opens = history.where((entry) => entry['Action'] == 'opened').length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(17, 7, 17, 16),
      children: [
        _heading('Статистика', 'История просмотра'),
        const SizedBox(height: 17),
        Row(
          children: [
            _metric('${marked.length}', 'Серий'),
            const SizedBox(width: 6),
            _metric('$minutes', 'Минут'),
            const SizedBox(width: 6),
            _metric('$opens', 'Открытий'),
          ],
        ),
        const SizedBox(height: 21),
        const Text(
          'Недавнее',
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
        ),
        if (history.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text(
              'История появится после открытия тайтла.',
              style: TextStyle(color: dim),
            ),
          ),
        for (final entry in history.take(30))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              entry['TitleName'] ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              [
                entry['Action'] == 'watched' ? 'Просмотрено' : 'Открыто',
                entry['Description'],
              ].whereType<String>().join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text(
              formatDate(fromTicks(entry['At'])),
              style: const TextStyle(fontSize: 10, color: dim),
            ),
          ),
      ],
    );
  }
}

Widget _heading(String name, String caption) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Text(
      name,
      style: const TextStyle(
        fontSize: 28,
        height: 1.12,
        fontWeight: FontWeight.w700,
      ),
    ),
    const SizedBox(height: 6),
    Text(caption, style: const TextStyle(color: dim)),
  ],
);

Widget _choices(
  String label,
  String selected,
  List<String> options,
  ValueChanged<String> onChange,
) => PopupMenuButton<String>(
  tooltip: label,
  onSelected: onChange,
  itemBuilder: (_) => options
      .map((name) => PopupMenuItem(value: name, child: Text(name)))
      .toList(),
  child: Chip(
    label: Text(selected),
    avatar: const Icon(Icons.expand_more, size: 17),
  ),
);

Widget _metric(String count, String label) => Expanded(
  child: Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            count,
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
          ),
          Text(label, style: const TextStyle(color: dim, fontSize: 12)),
        ],
      ),
    ),
  ),
);

class Cover extends StatelessWidget {
  const Cover({
    required this.title,
    this.width = 39,
    this.height = 52,
    super.key,
  });
  final Fields title;
  final double width, height;

  @override
  Widget build(BuildContext context) {
    final address = Uri.tryParse(title['Poster'] as String? ?? '');
    final host = address?.host ?? '';
    final catalogImage =
        address?.scheme == 'https' &&
        (host == 'static.tvmaze.com' ||
            host == 'shikimori.one' ||
            host == 'shikimori.io' ||
            host.endsWith('.shikimori.one') ||
            host.endsWith('.shikimori.io'));
    final placeholder = ColoredBox(
      color: raised,
      child: Center(
        child: Icon(
          category(title) == 'Чтение'
              ? Icons.book_outlined
              : Icons.movie_outlined,
          size: 20,
          color: dim,
        ),
      ),
    );
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: catalogImage
            ? Image.network(
                address.toString(),
                fit: BoxFit.cover,
                cacheWidth: 140,
                errorBuilder: (_, _, _) => placeholder,
              )
            : placeholder,
      ),
    );
  }
}

class BridgePage extends StatefulWidget {
  const BridgePage({required this.library, super.key});
  final MobileLibrary library;

  @override
  State<BridgePage> createState() => _BridgePageState();
}

class _BridgePageState extends State<BridgePage> {
  late final address = TextEditingController(text: widget.library.address);
  late final key = TextEditingController(text: widget.library.key);
  String? formError;
  bool hidden = true;

  @override
  void dispose() {
    address.dispose();
    key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Мост LettList')),
    body: ListenableBuilder(
      listenable: widget.library,
      builder: (context, _) {
        final library = widget.library;
        return ListView(
          padding: const EdgeInsets.all(17),
          children: [
            const Text(
              'Введи адрес для телефона и ключ из окна моста.',
              style: TextStyle(color: dim),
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
              controller: key,
              obscureText: hidden,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Ключ моста',
                suffixIcon: IconButton(
                  tooltip: hidden ? 'Показать ключ' : 'Скрыть ключ',
                  onPressed: () => setState(() => hidden = !hidden),
                  icon: Icon(
                    hidden
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: library.busy
                  ? null
                  : () async {
                      setState(() => formError = null);
                      try {
                        await library.configure(address.text, key.text);
                      } on FormatException catch (error) {
                        if (mounted) setState(() => formError = error.message);
                      }
                    },
              icon: const Icon(Icons.sync),
              label: Text(
                library.connected ? 'Синхронизировать' : 'Подключить',
              ),
            ),
            if (library.busy) const LinearProgressIndicator(),
            if ((formError ?? library.syncError) case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error,
                  style: const TextStyle(color: Color(0xfff1aaa8)),
                ),
              ),
            if (library.lastSync case final date?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Синхронизировано · ${formatDate(date)}',
                  style: const TextStyle(color: dim),
                ),
              ),
            if (library.connected)
              TextButton(
                onPressed: () {
                  unawaited(library.disconnect());
                  key.clear();
                  address.clear();
                },
                child: const Text('Отключить мост'),
              ),
          ],
        );
      },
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

Future<bool> _confirm(BuildContext context, String question) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(question),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Подтвердить'),
          ),
        ],
      ),
    ) ??
    false;

class TaskEditor extends StatefulWidget {
  const TaskEditor({required this.task, super.key});
  final Fields? task;

  @override
  State<TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<TaskEditor> {
  late final name = TextEditingController(text: widget.task?['Name']);
  late final duration = TextEditingController(
    text: '${widget.task?['FocusMinutes'] ?? 25}',
  );
  late DateTime? due = (widget.task?['Due'] as int? ?? 0) == 0
      ? null
      : fromTicks(widget.task!['Due']);
  String? error;

  @override
  void dispose() {
    name.dispose();
    duration.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      19,
      17,
      19,
      18 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.task == null ? 'Новое дело' : 'Изменить дело',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: name,
            maxLength: 256,
            decoration: const InputDecoration(labelText: 'Название'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: duration,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Таймер в минутах'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.notifications_outlined),
            title: Text(
              due == null ? 'Назначить напоминание' : formatDate(due!),
            ),
            onTap: _pickDate,
            trailing: due == null
                ? null
                : IconButton(
                    tooltip: 'Без напоминания',
                    onPressed: () => setState(() => due = null),
                    icon: const Icon(Icons.close),
                  ),
          ),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.redAccent)),
          FilledButton(
            onPressed: () {
              final minutes = int.tryParse(duration.text) ?? 0;
              if (name.text.trim().isEmpty || minutes < 1 || minutes > 240) {
                setState(
                  () => error =
                      'Введи название и длительность от 1 до 240 минут.',
                );
                return;
              }
              Navigator.pop(context, <String, dynamic>{
                'Id': widget.task?['Id'] ?? id(),
                'Name': name.text.trim(),
                'Done': widget.task?['Done'] ?? false,
                'Due': due == null ? 0 : ticks(due!),
                'FocusMinutes': minutes,
              });
            },
            child: const Text('Сохранить'),
          ),
          if (widget.task != null)
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, <String, dynamic>{'removed': true}),
              child: const Text('Удалить дело'),
            ),
        ],
      ),
    ),
  );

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

class TimerScreen extends StatefulWidget {
  const TimerScreen({required this.library, super.key});
  final MobileLibrary library;

  @override
  State<TimerScreen> createState() => _TimerScreenState();
}

class _TimerScreenState extends State<TimerScreen> {
  late final Timer clock;
  bool finished = false;

  @override
  void initState() {
    super.initState();
    clock = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (widget.library.focusEnd > 0) {
        if (widget.library.remaining == 0) {
          finished = true;
          widget.library.resetTimer(elapsed: true);
        }
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final active = library.focused;
    final seconds = finished
        ? 0
        : active
        ? (library.remaining / 1000).ceil()
        : library.durationMinutes * 60;
    final clock =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    final task = library.tasks
        .where((task) => task['Id'] == library.focusTask)
        .firstOrNull;
    return ListView(
      padding: const EdgeInsets.fromLTRB(17, 7, 17, 16),
      children: [
        _heading(
          'Таймер',
          task?['Name'] ?? (finished ? 'Время вышло' : 'Фокус на одной задаче'),
        ),
        const SizedBox(height: 17),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Icon(Icons.timer_outlined, size: 28),
                Text(
                  clock,
                  style: const TextStyle(
                    fontSize: 60,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: () async {
                        if (library.focusEnd > 0) {
                          library.pauseTimer();
                        } else {
                          await enableAlerts();
                          if (!mounted) return;
                          setState(() => finished = false);
                          library.runTimer();
                        }
                      },
                      child: Text(
                        library.focusEnd > 0
                            ? 'Пауза'
                            : active
                            ? 'Продолжить'
                            : 'Запустить',
                      ),
                    ),
                    FilledButton.tonal(
                      onPressed: () {
                        setState(() => finished = false);
                        library.resetTimer();
                      },
                      child: const Text('Сбросить'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 7,
          children: [
            for (final minutes in [5, 15, 25, 45, 60])
              ChoiceChip(
                label: Text('$minutes мин'),
                selected: library.durationMinutes == minutes,
                onSelected: active
                    ? null
                    : (_) {
                        setState(() => finished = false);
                        library.chooseDuration(minutes);
                      },
              ),
          ],
        ),
      ],
    );
  }
}
