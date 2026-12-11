import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'main.dart' show Cover, dim;
import 'themes.dart';
import 'ui_parts.dart';
import 'haptics.dart';

final _client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
final _base = Uri.parse('https://api.tvmaze.com/');

Future<Object?> _fetch(String path) async {
  final request = await _client
      .getUrl(_base.resolve(path))
      .timeout(const Duration(seconds: 8));
  final response = await request.close().timeout(const Duration(seconds: 8));
  final body = await MobileLibrary.readBody(response);
  if (response.statusCode != 200) {
    throw HttpException('HTTP ${response.statusCode}');
  }
  return jsonDecode(body);
}

class CatalogPage extends StatefulWidget {
  const CatalogPage({this.existing, super.key});
  final Fields? existing;

  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  late final query = TextEditingController(text: widget.existing?['Name']);
  List<Fields> results = [];
  String? note;
  bool busy = false;

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final words = query.text.trim();
    if (busy) return;
    if (words.length < 2) {
      setState(() => note = 'Введи хотя бы два символа.');
      return;
    }
    setState(() {
      busy = true;
      note = null;
    });
    try {
      final rows = await _fetch(
        'search/shows?q=${Uri.encodeQueryComponent(words)}',
      ) as List;
      if (!mounted) return;
      setState(() {
        results = rows
            .map((row) => (row['show'] as Map).cast<String, dynamic>())
            .take(15)
            .toList();
        note = results.isEmpty
            ? 'Совпадений нет. Попробуй оригинальное название.'
            : null;
      });
    } catch (_) {
      if (mounted) setState(() => note = 'Каталог TVmaze пока недоступен.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _choose(Fields show) async {
    if (busy) return;
    setState(() {
      busy = true;
      note = null;
    });
    try {
      final list = await _fetch("shows/${show['id']}/episodes") as List;
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final episodes =
          <Fields>[
            for (final episode in list)
              if (episode['season'] is int &&
                  episode['number'] is int &&
                  (episode['airdate'] as String? ?? '').compareTo(today) <= 0)
                {
                  'Key': "tvmaze:${episode['id']}",
                  'Season': episode['season'],
                  'Number': episode['number'],
                  'Name': episode['name'],
                  'Date': episode['airdate'],
                  'Minutes': episode['runtime'] ?? 0,
                },
          ]..sort((a, b) {
            final seasons = (a['Season'] as int).compareTo(b['Season']);
            return seasons == 0
                ? (a['Number'] as int).compareTo(b['Number'])
                : seasons;
          });
      if (!mounted) return;
      Navigator.of(context).pop(<String, dynamic>{
        ...(widget.existing ?? newTitle(show['name'])),
        'Kind': switch (show['type']) {
          'Animation' => 'Анимация',
          'Anime' => 'Аниме',
          _ => 'Сериал',
        },
        'Year': (show['premiered'] as String?)?.split('-').first,
        'CatalogId': show['id'],
        'CatalogUrl': show['url'],
        'Poster': show['image']?['medium'],
        'Episodes': episodes.isEmpty
            ? (widget.existing?['Episodes'] ?? episodes)
            : episodes,
        'ManualEpisodes':
            episodes.isEmpty && widget.existing?['ManualEpisodes'] == true,
      });
    } catch (_) {
      if (mounted) setState(() => note = 'Не удалось загрузить список серий.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ScrolledHeaderColumn(
      header: (scrolled) => LettSubpageHeader(
        title: widget.existing == null ? 'Добавить тайтл' : 'Найти в каталоге',
        scrolled: scrolled,
      ),
      body: Builder(
        builder: (context) => Padding(
          padding: EdgeInsets.fromLTRB(
            15,
            10 + HeaderInset.of(context),
            15,
            15 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: query,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search(),
                      decoration: const InputDecoration(
                        hintText: 'Название в TVmaze',
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: withHaptic(busy ? null : _search),
                    tooltip: 'Найти',
                    icon: const Icon(Icons.search),
                  ),
                ],
              ),
              if (widget.existing == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: withHaptic(
                      busy
                          ? null
                          : () async {
                              final title = await _editTitle(
                                context,
                                newTitle(query.text.trim()),
                                label: 'Добавить вручную',
                              );
                              if (title != null && context.mounted) {
                                Navigator.of(context).pop(title);
                              }
                            },
                    ),
                    child: const Text('Добавить вручную'),
                  ),
                ),
              if (busy) const LinearProgressIndicator(),
              if (note case final message?)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Text(message, style: const TextStyle(color: dim)),
                ),
              Expanded(
                child: ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (_, index) {
                    final show = results[index];
                    return ListTile(
                      onTap: withHaptic(busy ? null : () => _choose(show)),
                      leading: Cover(
                        title: {'Poster': show['image']?['medium']},
                      ),
                      title: Text(show['name']),
                      subtitle: Text(
                        (show['premiered'] as String?)?.split('-').first ?? '',
                      ),
                    );
                  },
                ),
              ),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Данные о сериалах · TVmaze',
                  style: TextStyle(color: dim, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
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
  MobileLibrary get library => widget.library;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final title = library.title(widget.id);
      if (title == null) {
        return Scaffold(
          body: ScrolledHeaderColumn(
            header: (scrolled) =>
                LettSubpageHeader(title: 'Тайтл', scrolled: scrolled),
            body: const Center(child: Text('Тайтл удалён из очереди.')),
          ),
        );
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
      return Scaffold(
        body: ScrolledHeaderColumn(
          header: (scrolled) => LettSubpageHeader(
            title: title['Kind'] ?? 'Тайтл',
            scrolled: scrolled,
            actions: [
              PopupMenuButton<String>(
                iconColor: context.lt.ink,
                onSelected: withHapticValue((action) => _edit(title, action)),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'edit',
                    child: Text('Изменить карточку'),
                  ),
                  if (video) ...[
                    const PopupMenuItem(
                      value: 'catalog',
                      child: Text('Найти в каталоге'),
                    ),
                    const PopupMenuItem(
                      value: 'manual',
                      child: Text('Настроить сезоны'),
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
                17 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Cover(title: title, width: 72, height: 101),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title['Name'],
                                style: const TextStyle(
                                  fontSize: 24,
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
                                ].whereType<String>().join(' · '),
                                style: const TextStyle(
                                  color: dim,
                                  fontSize: 12,
                                ),
                              ),
                              if (video &&
                                  (requiredCount > 0 ||
                                      releaseSummary != null)) ...[
                                if (requiredCount > 0) ...[
                                  const SizedBox(height: 8),
                                  LinearProgressIndicator(
                                    value: seenCount / requiredCount,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '$seenCount из $requiredCount',
                                    style: const TextStyle(
                                      color: dim,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                                if (releaseSummary != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    releaseSummary,
                                    style: const TextStyle(
                                      color: dim,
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
                  DropdownButtonFormField<String>(
                    initialValue:
                        statuses.containsKey(library.status(widget.id))
                        ? library.status(widget.id)
                        : 'planned',
                    key: ValueKey(library.status(widget.id)),
                    decoration: const InputDecoration(labelText: 'Статус'),
                    items: [
                      for (final entry in statuses.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    onChanged: withHapticValue((value) {
                      if (value != null) library.setStatus(widget.id, value);
                    }),
                  ),
                  const SizedBox(height: 17),
                  const Text(
                    'Эпизоды',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  if (picked == null) ...[
                    const Text(
                      'Привяжи каталог или задай количество серий.',
                      style: TextStyle(color: dim),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonal(
                          onPressed: withHaptic(() => _edit(title, 'catalog')),
                          child: const Text('Найти в каталоге'),
                        ),
                        TextButton(
                          onPressed: withHaptic(() => _edit(title, 'manual')),
                          child: const Text('Настроить сезоны'),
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
                      initialValue: picked['Key'],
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
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: withHaptic(() {
                        final seen = library.watched(widget.id, picked['Key']);
                        library.mark(title, picked, !seen);
                        setState(() {
                          selectedSeason = seen ? season : null;
                          selectedEpisode = seen ? picked['Key'] : null;
                        });
                      }),
                      icon: const Icon(Icons.check),
                      label: Text(
                        library.watched(widget.id, picked['Key'])
                            ? 'Снять отметку'
                            : 'Серия просмотрена',
                      ),
                    ),
                  ],
                ],
                if (link is String && link.isNotEmpty)
                  TextButton.icon(
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Открыть закладку'),
                    onPressed: withHaptic(() => _launch(link)),
                  ),
                if (title['CatalogUrl'] is String)
                  TextButton(
                    onPressed: withHaptic(() => _launch(title['CatalogUrl'])),
                    child: const Text('Карточка TVmaze'),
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось открыть ссылку.')),
        );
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
        }
      case 'edit':
        final changed = await _editTitle(context, title);
        if (changed != null && mounted) library.putTitle(changed);
      case 'manual':
        final result = await showDialog<List<int>>(
          context: context,
          builder: (_) => const _FieldsDialog(seasons: true),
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
      case 'delete':
        final confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Удалить «${title['Name']}»?'),
            actions: [
              TextButton(
                onPressed: withHaptic(() => Navigator.pop(context, false)),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: withHaptic(() => Navigator.pop(context, true)),
                child: const Text('Удалить'),
              ),
            ],
          ),
        );
        if (confirm != true || !mounted) return;
        library.removeTitle(widget.id);
        Navigator.of(context).pop();
    }
  }
}

Future<Fields?> _editTitle(
  BuildContext context,
  Fields title, {
  String label = 'Изменить карточку',
}) => showDialog<Fields>(
  context: context,
  builder: (_) => _FieldsDialog(title: title, label: label),
);

class _FieldsDialog extends StatefulWidget {
  const _FieldsDialog({this.title, this.label, this.seasons = false});
  final Fields? title;
  final String? label;
  final bool seasons;

  @override
  State<_FieldsDialog> createState() => _FieldsDialogState();
}

class _FieldsDialogState extends State<_FieldsDialog> {
  late final name = TextEditingController(text: widget.title?['Name']);
  late final link = TextEditingController(text: widget.title?['SourceUrl']);
  late final group = TextEditingController(text: widget.title?['Collection']);
  String? error;

  @override
  void dispose() {
    name.dispose();
    link.dispose();
    group.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.seasons ? 'Сезоны вручную' : widget.label!),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.seasons)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Количество серий в каждом сезоне через запятую, например 12, 24.',
              ),
            ),
          TextField(
            controller: name,
            decoration: InputDecoration(
              labelText: widget.seasons ? 'Серии по сезонам' : 'Название',
            ),
          ),
          if (!widget.seasons) ...[
            const SizedBox(height: 6),
            TextField(
              controller: link,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Закладка'),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: group,
              decoration: const InputDecoration(labelText: 'Подборка'),
            ),
          ],
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.redAccent)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: withHaptic(() => Navigator.pop(context)),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: withHaptic(_save),
        child: const Text('Сохранить'),
      ),
    ],
  );

  void _save() {
    final title = name.text.trim();
    if (widget.seasons) {
      final counts = title
          .split(',')
          .map((part) => int.tryParse(part.trim()) ?? 0)
          .toList();
      if (counts.any((count) => count < 1 || count > 1000) ||
          counts.fold(0, (a, b) => a + b) > 5000) {
        setState(
          () => error = 'Укажи от 1 до 1000 серий на сезон и до 5000 всего.',
        );
      } else {
        Navigator.of(context).pop(counts);
      }
      return;
    }
    final address = link.text.trim();
    final parsed = Uri.tryParse(address);
    if (title.isEmpty ||
        (address.isNotEmpty &&
            (parsed == null ||
                !['http', 'https'].contains(parsed.scheme) ||
                parsed.host.isEmpty))) {
      setState(() => error = 'Введи название и, если нужно, ссылку HTTP(S).');
      return;
    }
    Navigator.of(context).pop(<String, dynamic>{
      ...widget.title!,
      'Name': title,
      'SourceUrl': address.isEmpty ? null : address,
      'Collection': group.text.trim().isEmpty ? null : group.text.trim(),
    });
  }
}
