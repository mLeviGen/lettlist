import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'poster_cache.dart';

const device = MethodChannel('app.lettcups.lettlist/device');
const epochTicks = 621355968000000000;
int ticks(DateTime value) => epochTicks + value.millisecondsSinceEpoch * 10000;
DateTime fromTicks(int value) =>
    DateTime.fromMillisecondsSinceEpoch((value - epochTicks) ~/ 10000);

String id() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

typedef Records = Map<String, String>;
typedef Fields = Map<String, dynamic>;

const statuses = {
  'planned': 'В планах',
  'watching': 'Смотрю',
  'done': 'Просмотрено',
};

Map<String, dynamic> fields(String source) =>
    (jsonDecode(source) as Map).cast<String, dynamic>();
String pack(Fields value) => jsonEncode(_canonical(value));

Object? _canonical(Object? value) {
  if (value is List) return value.map(_canonical).toList();
  if (value is! Map) return value;
  final keys = value.keys.cast<String>().toList()..sort();
  return {for (final key in keys) key: _canonical(value[key])};
}

Records normalize(Records source) => {
  for (final entry in source.entries)
    entry.key:
        entry.key.startsWith('title/') ||
            entry.key.startsWith('task/') ||
            entry.key.startsWith('event/')
        ? pack(fields(entry.value))
        : entry.value,
};

Records merge(Records baseline, Records local, Records remote) {
  final result = Map<String, String>.of(remote);
  for (final entry in local.entries) {
    if (baseline[entry.key] != entry.value) result[entry.key] = entry.value;
  }
  for (final key in baseline.keys) {
    if (!local.containsKey(key)) result.remove(key);
  }
  return result;
}

Uri? endpoint(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  return uri.replace(
    path: '${uri.path.replaceFirst(RegExp(r'/+$'), '')}/v1/library',
  );
}

class MobileLibrary extends ChangeNotifier {
  MobileLibrary(this.file);

  final File file;
  Directory get cacheDir => Directory('${file.parent.path}/cache/posters');
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6);
  Records _records = {};
  Records _baseline = {};
  String address = '';
  String _key = '';
  String get key => _key;
  String themeId = 'silver';
  String profileName = '';
  String profileHandle = '';
  String _profileDeviceId = id();
  bool _profileIdPending = true;
  String get profileDeviceId => _profileDeviceId;
  String? syncError;
  String? storageError;
  bool busy = false;
  bool get connected => address.isNotEmpty;
  DateTime? lastSync;
  Timer? _poll;
  Timer? _push;
  Future<void> _writes = Future.value();
  int _config = 0;
  int get profileConnectionRevision => _config;
  String? _etag;
  bool _active = true;
  bool _disposed = false;

  Future<void> load() async {
    PosterCache.configure(cacheDir);
    if (await file.exists()) {
      final stored = fields(await file.readAsString());
      _records = normalize(_recordsFrom(stored['records']));
      _baseline = normalize(_recordsFrom(stored['baseline']));
      address = stored['address'] as String? ?? '';
      _key = stored['key'] as String? ?? '';
      themeId = stored['themeId'] as String? ?? 'silver';
      final profile = stored['profile'];
      if (profile is Map) {
        profileName = profile['name'] is String ? profile['name'] as String : '';
        profileHandle = profile['handle'] is String ? profile['handle'] as String : '';
        final device = profile['deviceId'];
        if (device is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(device)) {
          _profileDeviceId = device;
          _profileIdPending = false;
        }
      }
    }
  }

  Future<void> setProfile(String name, String handle) async {
    profileName = name.trim();
    profileHandle = handle.trim().replaceFirst(RegExp(r'^@+'), '').trim();
    await _save();
    _notify();
  }

  Future<List<({String id, String platform})>?> profileDevices() async {
    final libraryUri = endpoint(address);
    if (libraryUri == null) return null;
    final uri = libraryUri.replace(path: libraryUri.path.replaceFirst(RegExp(r'/library$'), '/devices'));
    final config = _config;
    try {
      final response = await _request(uri, 'GET', _key);
      final body = await readBody(response);
      if (_disposed || config != _config || response.statusCode != 200) return null;
      final entries = fields(body)['devices'];
      if (entries is! List) return null;
      return [
        for (final entry in entries)
          if (entry is Map &&
              entry['id'] is String &&
              (entry['platform'] == 'android' || entry['platform'] == 'windows'))
            (id: entry['id'] as String, platform: entry['platform'] as String),
      ];
    } on IOException {
      return null;
    } on TimeoutException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static Records _recordsFrom(Object? value) =>
      value is Map ? value.cast<String, String>() : {};

  void start() {
    _poll ??= Timer.periodic(const Duration(seconds: 45), (_) {
      if (_active) unawaited(sync());
    });
    unawaited(sync());
    unawaited(_alerts());
  }

  void active(bool active) {
    _active = active;
    if (active) {
      unawaited(sync());
      unawaited(_alerts());
    }
  }

  Future<void> configure(String address, String key) async {
    final next = address.trim();
    final secret = key.trim();
    if (endpoint(next) == null ||
        !RegExp(r'^[!-~]{24,512}$').hasMatch(secret)) {
      throw const FormatException(
        'Укажи адрес HTTP(S) и ключ моста без пробелов.',
      );
    }
    if (this.address != next || _key != secret) {
      _config++;
      _etag = null;
      this.address = next;
      _key = secret;
      _baseline = {};
      lastSync = null;
      await _save();
    }
    await sync();
  }

  Future<void> disconnect() async {
    _config++;
    _etag = null;
    address = '';
    _key = '';
    _baseline = {};
    lastSync = null;
    syncError = null;
    await _save();
    _notify();
  }

  Future<HttpClientResponse> _request(
    Uri uri,
    String method,
    String key, {
    String? etag,
    String? cacheTag,
    Records? records,
  }) async {
    final request = await _client
        .openUrl(method, uri)
        .timeout(const Duration(seconds: 8));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    request.headers.set('X-LettList-Device', _profileDeviceId);
    request.headers.set('X-LettList-Platform', 'android');
    if (etag != null) request.headers.set(HttpHeaders.ifMatchHeader, etag);
    if (cacheTag != null) {
      request.headers.set(HttpHeaders.ifNoneMatchHeader, cacheTag);
    }
    if (records != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'records': records}));
    }
    return request.close().timeout(const Duration(seconds: 8));
  }

  Future<void> sync() async {
    final uri = endpoint(address);
    if (_disposed || uri == null || busy) return;
    final config = _config;
    final key = _key;
    busy = true;
    syncError = null;
    _notify();
    try {
      for (var attempt = 0; attempt < 4; attempt++) {
        final cached = mapEquals(_baseline, _records) ? _etag : null;
        final response = await _request(uri, 'GET', key, cacheTag: cached);
        final body = await readBody(response);
        if (_disposed || config != _config) return;
        if (response.statusCode == 304) {
          lastSync = DateTime.now();
          if (!mapEquals(_baseline, _records)) _schedule();
          return;
        }
        _check(response.statusCode);
        final tag = response.headers.value(HttpHeaders.etagHeader);
        final incoming = fields(body)['records'];
        if (tag == null || incoming is! Map) {
          throw const FormatException('Сервер не ответил как мост LettList.');
        }
        if (_disposed || config != _config) return;
        final remote = normalize(_recordsFrom(incoming));
        final sent = Map<String, String>.of(_records);
        final next = merge(_baseline, sent, remote);
        final published = !mapEquals(next, remote);
        if (published) {
          final written = await _request(
            uri,
            'PUT',
            key,
            etag: tag,
            records: next,
          );
          await written.drain<void>().timeout(const Duration(seconds: 8));
          if (written.statusCode == 409) continue;
          _check(written.statusCode);
        }
        if (_disposed || config != _config) return;
        final visible = merge(sent, _records, next);
        final changed = !mapEquals(_records, visible);
        final checkpoint = !mapEquals(_baseline, next);
        _records = visible;
        _baseline = next;
        _etag = published ? null : tag;
        lastSync = DateTime.now();
        if (changed || checkpoint || _profileIdPending) await _save();
        if (changed) unawaited(_alerts());
        if (!mapEquals(visible, next)) _schedule();
        return;
      }
      syncError = 'Мост занят другим устройством. Повторим синхронизацию.';
    } on FormatException catch (error) {
      if (config == _config) syncError = error.message;
    } catch (_) {
      if (config == _config) {
        syncError = 'Мост недоступен. Изменения сохранены на телефоне.';
      }
    } finally {
      busy = false;
      if (config != _config) _schedule();
      _notify();
    }
  }

  static void _check(int status) {
    if (status == 401) {
      throw const FormatException('Мост отклонил ключ подключения.');
    }
    if (status != 200 && status != 204) throw HttpException('HTTP $status');
  }

  static Future<String> readBody(HttpClientResponse response) async {
    final buffer = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 8))) {
      if (buffer.length + chunk.length > 16 * 1024 * 1024) {
        throw const FormatException('Список слишком велик.');
      }
      buffer.addAll(chunk);
    }
    return utf8.decode(buffer);
  }

  Fields? _get(String key) {
    final value = _records[key];
    return value == null ? null : fields(value);
  }

  List<Fields> _of(String prefix) => [
    for (final entry in _records.entries)
      if (entry.key.startsWith(prefix)) fields(entry.value),
  ];

  List<Fields> get titles => _of('title/');
  List<Fields> get tasks => _of('task/');
  List<Fields> get history => _of('event/');
  Fields? title(String id) => _get('title/$id');
  String status(String id) => _records['status/$id'] ?? 'planned';
  bool watched(String id, String episode) =>
      _records.containsKey('mark/$id/$episode');
  List<Fields> episodes(Fields title) =>
      (title['Episodes'] as List? ?? []).cast<Fields>();
  int seen(Fields title) =>
      episodes(title).where((e) => watched(title['Id'], e['Key'])).length;

  Fields? next(Fields title) {
    for (final episode in episodes(title)) {
      if (!watched(title['Id'], episode['Key'])) return episode;
    }
    return null;
  }

  void setTheme(String id) {
    if (themeId == id) return;
    themeId = id;
    unawaited(_save());
    _notify();
  }

  void putTitle(Fields title) {
    _records["title/${title['Id']}"] = pack(title);
    _records.putIfAbsent("status/${title['Id']}", () => 'planned');
    _changed(alerts: (title['SequelDate'] as int? ?? 0) > 0);
  }

  void setTitleNotes(String titleId, String? notes) {
    final current = title(titleId);
    if (current == null) return;
    final trimmed = notes?.trim();
    final next = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    if (current['Notes'] == next) return;
    _records['title/$titleId'] = pack({...current, 'Notes': next});
    _changed();
  }

  void setSequelDate(String titleId, int sequelTicks) {
    final current = title(titleId);
    if (current == null) return;
    if ((current['SequelDate'] as int? ?? 0) == sequelTicks) return;
    _records['title/$titleId'] = pack({
      ...current,
      'SequelDate': sequelTicks,
    });
    _changed(alerts: true);
  }

  void renameCollection(
    String oldName,
    String newName, {
    String? onlyCategory,
  }) {
    final from = oldName.trim();
    final to = newName.trim();
    final nextValue = to.isEmpty ? null : to;
    var mutated = false;
    for (final key
        in _records.keys.where((k) => k.startsWith('title/')).toList()) {
      final item = fields(_records[key]!);
      if (onlyCategory != null && category(item) != onlyCategory) continue;
      final current = (item['Collection'] as String?)?.trim() ?? '';
      final matches = from.isEmpty ? current.isEmpty : current == from;
      if (!matches) continue;
      if ((item['Collection'] as String?) == nextValue) continue;
      _records[key] = pack({...item, 'Collection': nextValue});
      mutated = true;
    }
    if (mutated) _changed();
  }

  void clearCollection(String name) {
    final target = name.trim();
    if (target.isEmpty) return;
    var mutated = false;
    for (final key
        in _records.keys.where((k) => k.startsWith('title/')).toList()) {
      final item = fields(_records[key]!);
      final current = (item['Collection'] as String?)?.trim() ?? '';
      if (current != target) continue;
      _records[key] = pack({...item, 'Collection': null});
      mutated = true;
    }
    if (mutated) _changed();
  }

  void removeCollection(String name) {
    final target = name.trim();
    if (target.isEmpty) return;
    final ids = <String>[];
    for (final key
        in _records.keys.where((k) => k.startsWith('title/')).toList()) {
      final item = fields(_records[key]!);
      final current = (item['Collection'] as String?)?.trim() ?? '';
      if (current != target) continue;
      final titleId = item['Id'] as String?;
      if (titleId != null) ids.add(titleId);
    }
    if (ids.isEmpty) return;
    for (final titleId in ids) {
      _records.remove('title/$titleId');
      _records.remove('status/$titleId');
      _records.removeWhere((key, _) => key.startsWith('mark/$titleId/'));
    }
    _changed(alerts: true);
  }

  int totalWatchedMinutes() {
    var total = 0;
    for (final e in history) {
      final action = e['Action'];
      if (action == 'watched' || action == 'time') {
        total += (e['Minutes'] as num?)?.toInt() ?? 0;
      }
    }
    return total;
  }

  void replaceTitle(Fields title, {required bool matchEpisodes}) {
    final titleId = title['Id'] as String;
    final old = this.title(titleId);
    if (matchEpisodes &&
        old != null &&
        (old['ManualEpisodes'] == true ||
            title['ManualEpisodes'] == true ||
            old['CatalogId'] != title['CatalogId'])) {
      final marked = {
        for (final episode in episodes(old))
          if (watched(titleId, episode['Key']))
            (episode['Season'], episode['Number']): episode['Key'] as String,
      };
      for (final episode in episodes(title)) {
        final previous = marked[(episode['Season'], episode['Number'])];
        final current = episode['Key'] as String;
        if (previous == null || current == previous) continue;
        _records.remove('mark/$titleId/$previous');
        _records['mark/$titleId/$current'] = '1';
        for (final key
            in _records.keys
                .where((key) => key.startsWith('event/'))
                .toList()) {
          final event = fields(_records[key]!);
          if (event['TitleId'] == titleId && event['EpisodeKey'] == previous) {
            _records[key] = pack({
              ...event,
              'EpisodeKey': current,
              'Description': episodeLabel(episode),
            });
          }
        }
      }
    }
    putTitle(title);
  }

  void removeTitle(String id) {
    _records.remove('title/$id');
    _records.remove('status/$id');
    _records.removeWhere((key, _) => key.startsWith('mark/$id/'));
    _changed(alerts: true);
  }

  void setStatus(String id, String state) {
    if (title(id) == null) return;
    _records['status/$id'] = state;
    _changed();
  }

  void opened(Fields title) {
    _event(title, 'opened', next(title));
    _changed();
  }

  void mark(Fields title, Fields episode, bool value) {
    final titleId = title['Id'] as String;
    if (this.title(titleId) == null) return;
    final key = "mark/$titleId/${episode['Key']}";
    if (value) {
      if (_records.containsKey(key)) return;
      _records[key] = '1';
      _event(title, 'watched', episode);
    } else {
      _records.remove(key);
      _records.removeWhere((key, value) {
        if (!key.startsWith('event/')) return false;
        final entry = fields(value);
        return entry['Action'] == 'watched' &&
            entry['TitleId'] == titleId &&
            entry['EpisodeKey'] == episode['Key'];
      });
    }
    _records['status/$titleId'] = value && next(title) == null
        ? 'done'
        : 'watching';
    _changed();
  }

  void _event(Fields title, String action, Fields? episode) {
    final key = id();
    _records['event/$key'] = pack({
      'Id': key,
      'TitleId': title['Id'],
      'TitleName': title['Name'],
      'At': ticks(DateTime.now()),
      'Action': action,
      'EpisodeKey': episode?['Key'],
      'Description': episode == null ? null : episodeLabel(episode),
      'Minutes': action == 'watched' ? (episode?['Minutes'] ?? 0) : 0,
    });
  }

  void putTask(Fields task) {
    _records["task/${task['Id']}"] = pack(task);
    _changed(alerts: true);
  }

  void removeTask(String id) {
    _records.remove('task/$id');
    _changed(alerts: true);
  }

  Future<void> _alerts() async {
    if (!Platform.isAndroid) return;
    final now = DateTime.now();
    final cutoff = now.subtract(const Duration(days: 1));
    final entries = <Map<String, Object?>>[
      for (final task in tasks)
        if (task['Done'] != true && (task['Due'] as int? ?? 0) > 0)
          {
            'id': "task/${task['Id']}",
            'at': fromTicks(task['Due']).millisecondsSinceEpoch,
            'name': task['Name'],
            'title': 'Напоминание LettList',
          },
      for (final item in titles)
        if ((item['SequelDate'] as int? ?? 0) > 0)
          ...() {
            final when = fromTicks(item['SequelDate'] as int);
            if (when.isBefore(cutoff)) return const <Map<String, Object?>>[];
            final remindAt = when.subtract(const Duration(days: 3));
            final dd = when.day.toString().padLeft(2, '0');
            final mm = when.month.toString().padLeft(2, '0');
            final yyyy = when.year.toString().padLeft(4, '0');
            return [
              {
                'id': "sequel/${item['Id']}",
                'at': remindAt.millisecondsSinceEpoch,
                'name': 'Скоро продолжение «${item['Name']}» — $dd.$mm.$yyyy',
                'title': 'Продолжение LettList',
              },
            ];
          }(),
    ];
    try {
      await device.invokeMethod<void>('alerts', entries);
    } on MissingPluginException {
      // The Dart test host has no Android notification service.
    } on PlatformException {
      // Android can restrict scheduled notifications independently of the app.
    }
  }

  void _changed({bool alerts = false}) {
    unawaited(_save());
    _schedule();
    if (alerts) unawaited(_alerts());
    _notify();
  }

  void _schedule() {
    _push?.cancel();
    if (!connected || !_active || _disposed) return;
    _push = Timer(const Duration(seconds: 2), () => unawaited(sync()));
  }

  Future<void> flush() => _writes;

  Future<void> _save() {
    final snapshot = jsonEncode({
      'records': _records,
      'baseline': _baseline,
      'address': address,
      'key': _key,
      'themeId': themeId,
      'profile': {'name': profileName, 'handle': profileHandle, 'deviceId': _profileDeviceId},
    });
    _writes = _writes.then((_) async {
      try {
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(snapshot, flush: true);
        await temp.rename(file.path);
        _profileIdPending = false;
        storageError = null;
      } on FileSystemException {
        storageError = 'Телефон не смог сохранить список.';
        _notify();
      }
    });
    return _writes;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _push?.cancel();
    _client.close(force: true);
    super.dispose();
  }
}

String category(Fields title) => switch (title['Kind']) {
  'Манга' || 'Ранобэ' => 'Чтение',
  'Поиск' || 'Ссылка' => 'Ссылки',
  _ => 'Тайтлы',
};

String episodeLabel(Fields episode) {
  final season = episode['Season'] as int;
  final number = episode['Number'] as int;
  if (season == 0) return 'Фильм';
  return season >= 1900
      ? '$season · Серия $number'
      : 'Сезон $season · Серия $number';
}

Fields newTitle(String label) => {
  'Id': id(),
  'Name': label,
  'Kind': 'Сериал',
  'Year': null,
  'CatalogId': 0,
  'ManualEpisodes': false,
  'CatalogUrl': null,
  'Link': null,
  'SourceUrl': null,
  'Collection': null,
  'Poster': null,
  'Backdrop': null,
  'Notes': null,
  'SequelDate': 0,
  'Episodes': <Fields>[],
};
