import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'library.dart';

final _client = HttpClient()..connectionTimeout = const Duration(seconds: 6);

Future<List<Fields>> searchShikimori(String words) async {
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
  request.headers.set(HttpHeaders.userAgentHeader, 'LettList');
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
      'query(\$value:String!,\$page:PositiveInt!){animes(franchise:\$value,'
      'limit:50,page:\$page,order:aired_on){$_familyFields}}';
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

const _familyFields =
    'id name russian kind status episodes episodesAired duration url franchise '
    'airedOn{year date} related{relationKind anime{id}}';

Future<List<Fields>> _shikimoriByIds(Iterable<String> ids) async {
  const query =
      'query(\$value:String!){animes(ids:\$value,limit:50){$_familyFields}}';
  final parsed = await _shikimoriQuery(query, {'value': ids.join(',')});
  final animes =
      ((parsed is Map ? parsed['data'] : null) as Map?)?['animes'] as List?;
  return [
    for (final item in animes ?? const [])
      if (item is Map) item.cast<String, dynamic>(),
  ];
}

const _storyRelations = {
  'sequel',
  'prequel',
  'side_story',
  'parent_story',
  'summary',
  'full_story',
};

/// Everything worth watching around [chosen]: its Shikimori franchise plus
/// whatever its sequels and prequels lead to. A fresh season often has no
/// franchise on Shikimori yet, so the franchise alone misses it (or, picked
/// itself, leaves the title with a single season).
Future<List<Fields>> loadShikimoriFamily(Fields chosen) async {
  final chosenId = chosen['id']?.toString() ?? '';
  final found = <String, Fields>{};
  final franchises = <String>{};
  void add(Fields item) {
    final id = item['id']?.toString();
    if (id != null) found[id] = {...?found[id], ...item};
  }

  Future<void> loadFranchiseOf(Fields item) async {
    final name = (item['franchise'] as String?)?.trim() ?? '';
    if (name.isEmpty || !franchises.add(name)) return;
    (await _shikimoriFranchise(name)).forEach(add);
  }

  if (chosenId.isEmpty) return const [];
  if (chosen['related'] == null) {
    (await _shikimoriByIds([chosenId])).forEach(add);
  }
  add(chosen);
  await loadFranchiseOf(found[chosenId]!);

  // Walk the story links a few steps, so a season missing from the franchise
  // (or a franchise missing altogether) is still found.
  final walked = <String>{};
  for (var round = 0; round < 6 && found.length < 150; round++) {
    final missing = <String>{};
    for (final item in found.values.toList()) {
      final id = item['id'].toString();
      if (!_watchableKinds.contains(item['kind']) || !walked.add(id)) continue;
      for (final relation in (item['related'] as List?) ?? const []) {
        if (relation is! Map ||
            !_storyRelations.contains(relation['relationKind'])) {
          continue;
        }
        final next = (relation['anime'] as Map?)?['id']?.toString();
        if (next != null && !found.containsKey(next)) missing.add(next);
      }
    }
    if (missing.isEmpty) break;
    final fetched = await _shikimoriByIds(missing.take(50));
    if (fetched.isEmpty) break;
    for (final item in fetched) {
      add(item);
    }
    for (final item in fetched) {
      await loadFranchiseOf(item);
    }
  }
  return found.values.toList();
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

/// The Shikimori anime a title was added from, if its episodes come from it.
String? shikimoriPrimaryId(Fields title) {
  if (title['ManualEpisodes'] == true) return null;
  for (final part in (title['WatchParts'] as List?) ?? const []) {
    if (part is Map && part['Primary'] == true && part['CatalogKey'] != null) {
      return '${part['CatalogKey']}';
    }
  }
  final url = title['CatalogUrl'];
  final id = (title['CatalogId'] as num?)?.toInt() ?? 0;
  return url is String && url.contains('shikimori') && id > 0 ? '$id' : null;
}

/// The title with its parts and episodes brought up to [family], or null when
/// nothing changed. Episode keys stay the same, so watched marks are kept;
/// a part never loses episodes it already had.
Fields? mergeShikimoriFamily(Fields title, List<Fields> family) {
  final primaryId = shikimoriPrimaryId(title);
  final chosen = family.where((item) => '${item['id']}' == primaryId);
  if (chosen.isEmpty) return null;
  final plan = shikimoriPlan(
    chosen.first,
    family,
    (title['Name'] as String?) ?? '',
  );
  if (plan.episodes.isEmpty) return null;
  final oldReleased = <String, int>{
    for (final part in (title['WatchParts'] as List?) ?? const [])
      if (part is Map && part['CatalogKey'] != null)
        '${part['CatalogKey']}': (part['Released'] as num?)?.toInt() ?? 0,
  };
  final legacy = oldReleased.isEmpty;
  for (final episode in (title['Episodes'] as List?) ?? const []) {
    if (!legacy) break;
    final key = episode is Map ? episode['Key'] : null;
    final match = key is String
        ? RegExp(r'^shiki:(\d+):1:(\d+)$').firstMatch(key)
        : null;
    if (match == null) continue;
    // Titles added before watch parts existed: their single season counts as
    // released up to its last episode.
    oldReleased[match[1]!] = max(
      oldReleased[match[1]!] ?? 0,
      int.parse(match[2]!),
    );
  }
  final episodes = List<Fields>.of(plan.episodes);
  final parts = [
    for (final part in plan.parts)
      () {
        final key = part['CatalogKey'] as String;
        final released = max((part['Released'] as int), oldReleased[key] ?? 0);
        final total = part['Total'] as int;
        final have = episodes.where((e) => e['Season'] == part['Season']);
        for (var n = have.length + 1; n <= released; n++) {
          episodes.add({
            'Key': 'shiki:$key:1:$n',
            'Season': part['Season'],
            'Number': n,
            'Name': 'Серия $n',
            'Minutes': part['Minutes'],
            if ((part['Season'] as int) < 0) 'PartName': part['Name'],
          });
        }
        return {
          ...part,
          'Released': released,
          'Total': total == 0 ? 0 : max(total, released),
        };
      }(),
  ];
  final rank = {
    for (var i = 0; i < parts.length; i++) parts[i]['Season'] as int: i,
  };
  episodes.sort((a, b) {
    final bySeason = rank[a['Season']]!.compareTo(rank[b['Season']]!);
    return bySeason != 0
        ? bySeason
        : (a['Number'] as int).compareTo(b['Number'] as int);
  });
  final kept = keepEpisodeKeys(title, parts, episodes);
  // Watched marks and history point at episode keys. If any episode the title
  // had would lose its key, leave the title alone rather than orphan marks.
  final keys = {for (final episode in kept) episode['Key']};
  for (final episode in (title['Episodes'] as List?) ?? const []) {
    if (episode is Map && !keys.contains(episode['Key'])) return null;
  }
  if (jsonEncode(parts) == jsonEncode(title['WatchParts']) &&
      jsonEncode(kept) == jsonEncode(title['Episodes'])) {
    return null;
  }
  return {...title, 'WatchParts': parts, 'Episodes': kept};
}

/// [episodes] for [parts], with the keys [old] already had for the same part
/// and number. Titles set up elsewhere (TVmaze, a manual plan, the old
/// desktop app) keep keys such as `manual:1:3` or `tvmaze:…` that their
/// watched marks point at.
List<Fields> keepEpisodeKeys(
  Fields? old,
  List<Fields> parts,
  List<Fields> episodes,
) {
  if (old == null) return episodes;
  final oldParts = [
    for (final part in (old['WatchParts'] as List?) ?? const [])
      if (part is Map) part.cast<String, dynamic>(),
  ];
  final primaryKey = parts
      .where((part) => part['Primary'] == true)
      .map((part) => part['CatalogKey'])
      .firstOrNull;
  final oldSeasonOf = <Object?, int>{};
  for (final part in oldParts) {
    final season = (part['Season'] as num?)?.toInt();
    if (season == null) continue;
    final key =
        part['CatalogKey'] ?? (part['Primary'] == true ? primaryKey : null);
    if (key != null) oldSeasonOf.putIfAbsent('$key', () => season);
  }
  final oldEpisodes = [
    for (final episode in (old['Episodes'] as List?) ?? const [])
      if (episode is Map) episode.cast<String, dynamic>(),
  ];
  if (oldParts.isEmpty && primaryKey != null && oldEpisodes.isNotEmpty) {
    // A title from before watch parts: its one season is the chosen entry.
    final seasons = {
      for (final episode in oldEpisodes) (episode['Season'] as num).toInt(),
    };
    if (seasons.length == 1) oldSeasonOf['$primaryKey'] = seasons.single;
  }
  final oldKey = <(int, int), String>{
    for (final episode in oldEpisodes)
      ((episode['Season'] as num).toInt(), (episode['Number'] as num).toInt()):
          episode['Key'] as String,
  };
  final partKeyOf = <int, String>{
    for (final part in parts) part['Season'] as int: '${part['CatalogKey']}',
  };
  return [
    for (final episode in episodes)
      () {
        final season = oldSeasonOf[partKeyOf[episode['Season']]];
        final key = season == null
            ? null
            : oldKey[(season, episode['Number'] as int)];
        return key == null ? episode : {...episode, 'Key': key};
      }(),
  ];
}

final _checkedAt = <String, DateTime>{};
var _refreshing = false;

/// Brings anime from Shikimori up to date: newly aired episodes and seasons
/// that appeared after the title was added. Each title is asked at most once
/// in a while, and a run touches only a few titles to stay within
/// Shikimori's request limits.
Future<void> refreshShikimoriTitles(
  MobileLibrary library, {
  String? onlyId,
}) async {
  if (_refreshing) return;
  _refreshing = true;
  try {
    final now = DateTime.now();
    final gap = onlyId == null
        ? const Duration(hours: 2)
        : const Duration(minutes: 20);
    final candidates = [
      for (final title
          in onlyId == null ? library.titles : [?library.title(onlyId)])
        if (shikimoriPrimaryId(title) != null &&
            (onlyId != null ||
                library.status(title['Id'] as String) != 'done' ||
                library.waitsForRelease(title)) &&
            now.difference(_checkedAt[title['Id']] ?? DateTime(2000)) > gap)
          title,
    ].take(8);
    for (final title in candidates) {
      final id = title['Id'] as String;
      _checkedAt[id] = now;
      final primary = shikimoriPrimaryId(title)!;
      final List<Fields> family;
      try {
        family = await loadShikimoriFamily({'id': primary});
      } catch (_) {
        continue;
      }
      final current = library.title(id);
      if (current == null || shikimoriPrimaryId(current) != primary) continue;
      final merged = mergeShikimoriFamily(current, family);
      if (merged != null) library.putTitle(merged);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  } finally {
    _refreshing = false;
  }
}
