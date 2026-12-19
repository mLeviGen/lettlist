import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'main.dart' show Cover, dim;
import 'themes.dart';
import 'ui_parts.dart';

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

enum _CatalogSource { shikimori, tvmaze }

Future<List<Fields>> _searchShikimori(String words) async {
  const query =
      r'query($value:String!){animes(search:$value,limit:15){id name russian kind status episodes episodesAired duration url franchise airedOn{year} poster{mainUrl originalUrl}}}';
  final parsed = await _shikimoriQuery(query, {'value': words});
  final animes =
      ((parsed is Map ? parsed['data'] : null) as Map?)?['animes'] as List?;
  if (animes == null) return const [];
  return [
    for (final item in animes)
      if (item is Map)
        <String, dynamic>{
          '_source': 'shikimori',
          ...item.cast<String, dynamic>(),
        },
  ];
}

Future<Object?> _shikimoriQuery(
  String query,
  Map<String, Object?> variables,
) async {
  final request = await _client
      .postUrl(Uri.parse('https://shikimori.io/api/graphql'))
      .timeout(const Duration(seconds: 8));
  request.headers.contentType = ContentType.json;
  request.headers.set(HttpHeaders.userAgentHeader, 'LettList/1.1.5');
  request.add(
    utf8.encode(jsonEncode({'query': query, 'variables': variables})),
  );
  final response = await request.close().timeout(const Duration(seconds: 8));
  final body = await MobileLibrary.readBody(response);
  if (response.statusCode != 200) {
    throw HttpException('HTTP ${response.statusCode}');
  }
  return jsonDecode(body);
}

/// Every entry of a Shikimori franchise (seasons, films, OVA…), oldest first.
/// Shikimori keeps each season as its own anime, so one search hit alone
/// would give the title a single season.
Future<List<Fields>> _shikimoriFranchise(String franchise) async {
  const query =
      r'query($value:String!,$page:PositiveInt!){animes(franchise:$value,limit:50,page:$page,order:aired_on){id name russian kind status episodes episodesAired duration url airedOn{year date} related{relationKind anime{id}}}}';
  final found = <Fields>[];
  for (var page = 1; page <= 3; page++) {
    final parsed = await _shikimoriQuery(query, {
      'value': franchise,
      'page': page,
    });
    final animes =
        ((parsed is Map ? parsed['data'] : null) as Map?)?['animes'] as List?;
    if (animes == null) break;
    found.addAll(animes.whereType<Map>().map((a) => a.cast<String, dynamic>()));
    if (animes.length < 50) break;
  }
  return found;
}

const _watchableKinds = {
  'tv',
  'tv_short',
  'movie',
  'ova',
  'ona',
  'special',
  'tv_special',
};

String _partKind(String? kind) => switch (kind) {
  'movie' => 'Фильм',
  'ova' => 'OVA',
  'ona' => 'ONA',
  'special' || 'tv_special' => 'Спецвыпуск',
  _ => 'Сезон',
};

/// Turns a franchise into watch parts: the chosen entry and the sequels that
/// follow it are required, everything else (prequels, OVA, spin-offs) can be
/// picked but does not count towards progress.
({List<Fields> parts, List<Fields> episodes}) shikimoriPlan(
  Fields chosen,
  List<Fields> franchise,
  String chosenLabel,
) {
  final chosenId = chosen['id']?.toString() ?? '0';
  final byId = <String, Fields>{
    for (final item in franchise)
      if (_watchableKinds.contains(item['kind'])) item['id'].toString(): item,
  };
  byId[chosenId] = {...?byId[chosenId], ...chosen};

  final required = <String>{chosenId};
  final queue = [chosenId];
  while (queue.isNotEmpty) {
    for (final relation
        in (byId[queue.removeLast()]?['related'] as List?) ?? const []) {
      if (relation is! Map || relation['relationKind'] != 'sequel') continue;
      final next = (relation['anime'] as Map?)?['id']?.toString();
      if (next != null && byId.containsKey(next) && required.add(next)) {
        queue.add(next);
      }
    }
  }

  String date(Fields item) =>
      ((item['airedOn'] as Map?)?['date'] as String?) ?? '9999';
  final ordered = byId.values.toList()
    ..sort((a, b) {
      final byDate = date(a).compareTo(date(b));
      if (byDate != 0) return byDate;
      return (int.tryParse('${a['id']}') ?? 0).compareTo(
        int.tryParse('${b['id']}') ?? 0,
      );
    });

  // Names like "Госпожа Кагуя: в любви как на войне — Первый поцелуй" lose
  // the shared beginning, so the season picker shows what differs.
  final franchiseRoot = ordered
      .where((item) => _partKind(item['kind']) == 'Сезон')
      .map((item) => (item['russian'] as String?)?.trim() ?? '')
      .firstWhere((name) => name.isNotEmpty, orElse: () => chosenLabel);
  String partName(Fields item, String kind) {
    final ru = (item['russian'] as String?)?.trim() ?? '';
    var name = ru.isNotEmpty ? ru : (item['name'] as String?)?.trim() ?? '';
    if (franchiseRoot.isNotEmpty && name.startsWith(franchiseRoot)) {
      name = name
          .substring(franchiseRoot.length)
          .replaceFirst(RegExp(r'^[\s.:—–\-]+'), '')
          .trim();
    }
    return name.isEmpty ? kind : name;
  }

  final parts = <Fields>[];
  final episodes = <Fields>[];
  var seasons = 0;
  var extras = 0;
  for (final item in ordered) {
    final id = item['id'].toString();
    final kind = _partKind(item['kind'] as String?);
    final status = item['status'] as String? ?? '';
    final aired = max(0, (item['episodesAired'] as num?)?.toInt() ?? 0);
    var total = max(0, (item['episodes'] as num?)?.toInt() ?? 0);
    if (kind == 'Фильм' && total == 0) total = 1;
    final released = status == 'released' ? max(aired, total) : aired;
    total = total == 0 ? 0 : max(total, released);
    final count = total > 0 ? total : released;
    final rawMinutes = (item['duration'] as num?)?.toInt() ?? 0;
    final minutes = rawMinutes > 0 ? rawMinutes : 24;
    final season = kind == 'Сезон' ? ++seasons : -(++extras);
    final name = kind == 'Сезон' ? 'Сезон $season' : partName(item, kind);
    parts.add({
      'Season': season,
      'Name': name,
      'Kind': kind,
      'CatalogKey': id,
      'CatalogUrl': item['url'],
      'Required': required.contains(id),
      'Primary': id == chosenId,
      'Released': released,
      'Total': total,
      'Airing': status == 'ongoing' || status == 'anons',
      'Minutes': minutes,
    });
    for (var n = 1; n <= count; n++) {
      episodes.add({
        'Key': 'shiki:$id:1:$n',
        'Season': season,
        'Number': n,
        'Name': 'Серия $n',
        'Minutes': minutes,
        if (season < 0) 'PartName': name,
      });
    }
  }
  return (parts: parts, episodes: episodes);
}

class CatalogPage extends StatefulWidget {
  const CatalogPage({this.existing, super.key});
  final Fields? existing;

  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  late final query = TextEditingController(text: widget.existing?['Name']);
  late _CatalogSource _source =
      (widget.existing?['Kind'] == null || widget.existing?['Kind'] == 'Аниме')
      ? _CatalogSource.shikimori
      : _CatalogSource.tvmaze;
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
      setState(() => note = tr('Введи хотя бы два символа.'));
      return;
    }
    setState(() {
      busy = true;
      note = null;
    });
    try {
      final List<Fields> nextResults;
      if (_source == _CatalogSource.shikimori) {
        nextResults = await _searchShikimori(words);
      } else {
        final rows = await _fetch(
          'search/shows?q=${Uri.encodeQueryComponent(words)}',
        ) as List;
        nextResults = rows
            .map((row) => <String, dynamic>{
              '_source': 'tvmaze',
              ...(row['show'] as Map).cast<String, dynamic>(),
            })
            .take(15)
            .toList();
      }
      if (!mounted) return;
      setState(() {
        results = nextResults;
        note = results.isEmpty
            ? tr('Совпадений нет. Попробуй другое название или источник.')
            : null;
      });
    } catch (_) {
      if (mounted) {
        final name = _source == _CatalogSource.shikimori ? 'Shikimori' : 'TVmaze';
        setState(() => note = trCatalogUnavailable(name));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _chooseShikimori(Fields anime) async {
    final idStr = anime['id']?.toString() ?? '0';
    final catalogId = int.tryParse(idStr) ?? 0;
    final ru = (anime['russian'] as String?)?.trim() ?? '';
    final orig = (anime['name'] as String?)?.trim() ?? '';
    final label = ru.isNotEmpty ? ru : orig;
    final posterMap = anime['poster'] as Map?;
    final posterUrl =
        (posterMap?['mainUrl'] as String?) ??
        (posterMap?['originalUrl'] as String?);
    final existingPoster = (widget.existing?['Poster'] as String?)?.trim();
    final year = ((anime['airedOn'] as Map?)?['year'] as num?)
        ?.toInt()
        .toString();

    var franchise = <Fields>[];
    final franchiseName = (anime['franchise'] as String?)?.trim() ?? '';
    if (franchiseName.isNotEmpty) {
      setState(() {
        busy = true;
        note = null;
      });
      try {
        franchise = await _shikimoriFranchise(franchiseName);
      } catch (_) {
        // Without the franchise the chosen entry alone still makes a title.
      } finally {
        if (mounted) setState(() => busy = false);
      }
    }
    final plan = shikimoriPlan(anime, franchise, label);

    if (!mounted) return;
    Navigator.of(context).pop(<String, dynamic>{
      ...(widget.existing ?? newTitle(label)),
      'Kind': widget.existing?['Kind'] ?? 'Аниме',
      'Year': year ?? widget.existing?['Year'],
      'CatalogId': catalogId,
      'CatalogUrl': anime['url'],
      if (posterUrl != null ||
          (existingPoster != null && existingPoster.isNotEmpty))
        'Poster': (existingPoster != null && existingPoster.isNotEmpty)
            ? existingPoster
            : posterUrl,
      'WatchParts': plan.episodes.isEmpty
          ? (widget.existing?['WatchParts'])
          : plan.parts,
      'Episodes': plan.episodes.isEmpty
          ? (widget.existing?['Episodes'] ?? plan.episodes)
          : plan.episodes,
      'ManualEpisodes':
          plan.episodes.isEmpty && widget.existing?['ManualEpisodes'] == true,
    });
  }

  Future<void> _choose(Fields show) async {
    if (busy) return;
    if (show['_source'] == 'shikimori') {
      await _chooseShikimori(show);
      return;
    }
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
      final existingPoster = (widget.existing?['Poster'] as String?)?.trim();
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
        'Poster': (existingPoster != null && existingPoster.isNotEmpty)
            ? existingPoster
            : show['image']?['medium'],
        'Episodes': episodes.isEmpty
            ? (widget.existing?['Episodes'] ?? episodes)
            : episodes,
        'ManualEpisodes':
            episodes.isEmpty && widget.existing?['ManualEpisodes'] == true,
      });
    } catch (_) {
      if (mounted) setState(() => note = tr('Не удалось загрузить список серий.'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ScrolledHeaderColumn(
      header: (scrolled) => LettSubpageHeader(
        title: widget.existing == null
            ? tr('Добавить тайтл')
            : tr('Найти в каталоге'),
        scrolled: scrolled,
      ),
      body: Builder(
        builder: (context) => Padding(
          padding: EdgeInsets.fromLTRB(
            kPageGutter,
            10 + HeaderInset.of(context),
            kPageGutter,
            15 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            children: [
              Row(
                children: [
                  ChoiceChip(
                    label: const Text('Shikimori'),
                    selected: _source == _CatalogSource.shikimori,
                    onSelected: busy
                        ? null
                        : (_) {
                            if (_source == _CatalogSource.shikimori) return;
                            setState(() {
                              _source = _CatalogSource.shikimori;
                              results = [];
                              note = null;
                            });
                            if (query.text.trim().length >= 2) _search();
                          },
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('TVmaze'),
                    selected: _source == _CatalogSource.tvmaze,
                    onSelected: busy
                        ? null
                        : (_) {
                            if (_source == _CatalogSource.tvmaze) return;
                            setState(() {
                              _source = _CatalogSource.tvmaze;
                              results = [];
                              note = null;
                            });
                            if (query.text.trim().length >= 2) _search();
                          },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: query,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search(),
                      decoration: InputDecoration(
                        labelText: _source == _CatalogSource.shikimori
                            ? tr('Поиск в Shikimori')
                            : tr('Поиск в TVmaze'),
                        hintText: tr('Название тайтла'),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : _search,
                    tooltip: tr('Найти'),
                    icon: const Icon(Icons.search),
                  ),
                ],
              ),
              if (widget.existing == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: busy
                        ? null
                        : () async {
                            final title = await _editTitle(
                              context,
                              newTitle(query.text.trim()),
                              label: tr('Добавить вручную'),
                            );
                            if (title != null && context.mounted) {
                              Navigator.of(context).pop(title);
                            }
                          },
                    child: Text(tr('Добавить вручную')),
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
                    final item = results[index];
                    if (item['_source'] == 'shikimori') {
                      final ru = (item['russian'] as String?)?.trim() ?? '';
                      final orig = (item['name'] as String?)?.trim() ?? '';
                      final year =
                          ((item['airedOn'] as Map?)?['year'])?.toString();
                      final eps = (item['episodes'] as num?)?.toInt() ?? 0;
                      final dur = (item['duration'] as num?)?.toInt() ?? 0;
                      final poster = (item['poster'] as Map?)?['mainUrl'];
                      final sub = [
                        ?year,
                        if (eps > 0) trRetroEpisodesCount(eps),
                        if (dur > 0) trRetroMinutesCount(dur),
                        if (ru.isNotEmpty && orig.isNotEmpty && orig != ru) orig,
                      ].join(' · ');
                      return ListTile(
                        onTap: busy ? null : () => _choose(item),
                        leading: Cover(title: {'Poster': poster}),
                        title: Text(ru.isNotEmpty ? ru : orig),
                        subtitle: sub.isEmpty ? null : Text(sub),
                      );
                    }
                    return ListTile(
                      onTap: busy ? null : () => _choose(item),
                      leading: Cover(
                        title: {'Poster': item['image']?['medium']},
                      ),
                      title: Text(item['name']),
                      subtitle: Text(
                        (item['premiered'] as String?)?.split('-').first ?? '',
                      ),
                    );
                  },
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _source == _CatalogSource.shikimori
                      ? tr('Данные об аниме · Shikimori')
                      : tr('Данные о сериалах · TVmaze'),
                  style: const TextStyle(color: dim, fontSize: 12),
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
                LettSubpageHeader(title: tr('Тайтл'), scrolled: scrolled),
            body: Center(child: Text(tr('Тайтл удалён из очереди.'))),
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
            title: tr((title['Kind'] as String?) ?? 'Тайтл'),
            scrolled: scrolled,
            actions: [
              PopupMenuButton<String>(
                iconColor: context.lt.ink,
                onSelected: (action) => _edit(title, action),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'edit',
                    child: Text(tr('Изменить карточку')),
                  ),
                  if (video) ...[
                    PopupMenuItem(
                      value: 'catalog',
                      child: Text(tr('Найти в каталоге')),
                    ),
                    PopupMenuItem(
                      value: 'manual',
                      child: Text(tr('Настроить сезоны')),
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
          body: Builder(
            builder: (context) => ListView(
              padding: EdgeInsets.fromLTRB(
                kPageGutter,
                10 + HeaderInset.of(context),
                kPageGutter,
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
                                  if (title['Kind'] case final String kind)
                                    tr(kind),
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
                                    trCountOf(seenCount, requiredCount),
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
                    decoration: InputDecoration(labelText: tr('Статус')),
                    items: [
                      for (final entry in statuses.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(tr(entry.value)),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) library.setStatus(widget.id, value);
                    },
                  ),
                  const SizedBox(height: 17),
                  Text(
                    tr('Эпизоды'),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (picked == null) ...[
                    Text(
                      tr('Привяжи каталог или задай количество серий.'),
                      style: const TextStyle(color: dim),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonal(
                          onPressed: () => _edit(title, 'catalog'),
                          child: Text(tr('Найти в каталоге')),
                        ),
                        TextButton(
                          onPressed: () => _edit(title, 'manual'),
                          child: Text(tr('Настроить сезоны')),
                        ),
                      ],
                    ),
                  ] else ...[
                    DropdownButtonFormField<int>(
                      key: ValueKey(season),
                      initialValue: season,
                      menuMaxHeight: 290,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('Сезон')),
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
                      onChanged: (value) => setState(() {
                        selectedSeason = value;
                        selectedEpisode = null;
                      }),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      key: ValueKey(picked['Key']),
                      initialValue: picked['Key'],
                      menuMaxHeight: 335,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('Серия')),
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
                      onChanged: (value) =>
                          setState(() => selectedEpisode = value),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: () {
                        final seen = library.watched(widget.id, picked['Key']);
                        library.mark(title, picked, !seen);
                        setState(() {
                          selectedSeason = seen ? season : null;
                          selectedEpisode = seen ? picked['Key'] : null;
                        });
                      },
                      icon: const Icon(Icons.check),
                      label: Text(
                        library.watched(widget.id, picked['Key'])
                            ? tr('Снять отметку')
                            : tr('Серия просмотрена'),
                      ),
                    ),
                  ],
                ],
                if (link is String && link.isNotEmpty)
                  TextButton.icon(
                    icon: const Icon(Icons.open_in_new),
                    label: Text(tr('Открыть закладку')),
                    onPressed: () => _launch(link),
                  ),
                if (title['CatalogUrl'] is String)
                  TextButton(
                    onPressed: () => _launch(title['CatalogUrl']),
                    child: Text(catalogPageLabel(title['CatalogUrl'])),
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
          SnackBar(content: Text(tr('Не удалось открыть ссылку.'))),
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
            title: Text(trDeleteTitleConfirm('${title['Name'] ?? ''}')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('Отмена')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr('Удалить')),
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
  String? label,
}) => showDialog<Fields>(
  context: context,
  builder: (_) =>
      _FieldsDialog(title: title, label: label ?? tr('Изменить карточку')),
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
    title: Text(widget.seasons ? tr('Сезоны вручную') : widget.label!),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.seasons)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                tr(
                  'Количество серий в каждом сезоне через запятую, например 12, 24.',
                ),
              ),
            ),
          TextField(
            controller: name,
            decoration: InputDecoration(
              labelText: widget.seasons
                  ? tr('Серии по сезонам')
                  : tr('Название'),
            ),
          ),
          if (!widget.seasons) ...[
            const SizedBox(height: 6),
            TextField(
              controller: link,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(labelText: tr('Закладка')),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: group,
              decoration: InputDecoration(labelText: tr('Подборка')),
            ),
          ],
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.redAccent)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Отмена')),
      ),
      FilledButton(onPressed: _save, child: Text(tr('Сохранить'))),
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
          () => error = tr(
            'Укажи от 1 до 1000 серий на сезон и до 5000 всего.',
          ),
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
      setState(
        () => error = tr('Введи название и, если нужно, ссылку HTTP(S).'),
      );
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

String catalogPageLabel(String address) => tr(
  address.contains('shikimori') ? 'Карточка Shikimori' : 'Карточка TVmaze',
);
