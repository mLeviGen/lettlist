import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:letthub_sdk/letthub_sdk.dart';

import 'haptics.dart';
import 'l10n.dart';
import 'letthub_sync.dart';
import 'local_images.dart';
import 'poster_cache.dart';

export 'l10n.dart';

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

const _profileNameKey = 'profile/name';
const _profileHandleKey = 'profile/handle';
bool _isProfileField(String key) =>
    key == _profileNameKey || key == _profileHandleKey;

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
    if (baseline[entry.key] != entry.value ||
        (_isProfileField(entry.key) && !remote.containsKey(entry.key))) {
      result[entry.key] = entry.value;
    }
  }
  for (final key in baseline.keys) {
    if (!local.containsKey(key) && !_isProfileField(key)) result.remove(key);
  }
  return result;
}

Uri? endpointFor(String input, String route) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final base = uri.path.replaceFirst(
    RegExp(r'(/v1/(library|ping|pair(/redeem)?))?/*$'),
    '',
  );
  final suffix = route.startsWith('/') ? route : '/$route';
  return uri.replace(path: '$base$suffix');
}

Uri? endpoint(String input) => endpointFor(input, '/v1/library');

bool isLocalBridgeAddress(String input) {
  final host = Uri.tryParse(input.trim())?.host.toLowerCase() ?? '';
  if (host.isEmpty) return false;
  if (host == 'localhost' || host.endsWith('.local')) {
    return true;
  }
  final parts = host.split('.');
  if (parts.length == 4 && InternetAddress.tryParse(host) != null) {
    final a = int.parse(parts[0]);
    final b = int.parse(parts[1]);
    return a == 127 ||
        a == 10 ||
        (a == 192 && b == 168) ||
        (a == 172 && b >= 16 && b <= 31);
  }
  return false;
}

({String local, String remote, String key})? parseBridgeLink(String raw) =>
    _parseBridgeLink(raw);

({String local, String remote, String key})? _parseBridgeLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final linkMatch = RegExp(
    r'lettlist://bridge(?:\?[^\s]+)?',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (linkMatch != null) {
    final uri = Uri.tryParse(linkMatch.group(0)!);
    if (uri == null) return null;
    final qp = uri.queryParameters;
    final localRaw = (qp['local'] ?? qp['address'] ?? qp['url'] ?? '').trim();
    final remoteRaw = (qp['remote'] ?? '').trim();
    final key = (qp['key'] ?? '').trim();
    final local = localRaw.isNotEmpty && endpoint(localRaw) != null
        ? localRaw
        : '';
    final remote = remoteRaw.isNotEmpty && endpoint(remoteRaw) != null
        ? remoteRaw
        : '';
    if (local.isEmpty && remote.isEmpty && key.isEmpty) return null;
    return (local: local, remote: remote, key: key);
  }

  var local = '';
  var remote = '';
  var loopbackFallback = '';
  var key = '';

  final urlPattern = RegExp(r'''https?://[^\s<>"'`]+''', caseSensitive: false);
  final keyPattern = RegExp(
    r'(?:^|\s)(?:key|ключ(?:\s+моста)?)\s*[:=]\s*([!-~]{24,512})',
    caseSensitive: false,
  );

  for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final lower = line.toLowerCase();

    if (key.isEmpty) {
      final km = keyPattern.firstMatch(line);
      if (km != null) {
        key = km.group(1)!.trim();
      }
    }

    for (final match in urlPattern.allMatches(line)) {
      final candidate = match.group(0)!.replaceFirst(RegExp(r'[.,;)\]]+$'), '');
      if (endpoint(candidate) == null) continue;
      final host = Uri.tryParse(candidate)?.host.toLowerCase() ?? '';
      final isLoopback = host == 'localhost' || host.startsWith('127.');
      if (isLoopback) {
        if (loopbackFallback.isEmpty) loopbackFallback = candidate;
        continue;
      }
      final taggedRemote =
          lower.contains('remote') ||
          lower.contains('вне дома') ||
          lower.contains('tailscale') ||
          lower.contains('сервер');
      final taggedLocal =
          !taggedRemote &&
          (lower.contains('local') ||
              lower.contains('дома') ||
              lower.contains('wi-fi') ||
              lower.contains('wifi') ||
              lower.contains('lan'));

      if (taggedRemote) {
        if (remote.isEmpty) remote = candidate;
      } else if (taggedLocal) {
        if (local.isEmpty) local = candidate;
      } else if (isLocalBridgeAddress(candidate)) {
        if (local.isEmpty) local = candidate;
      } else {
        if (remote.isEmpty) remote = candidate;
      }
    }
  }

  if (local.isEmpty && remote.isEmpty && loopbackFallback.isNotEmpty) {
    local = loopbackFallback;
  }

  if ((local.isEmpty && remote.isEmpty) || key.isEmpty) return null;
  return (local: local, remote: remote, key: key);
}

typedef CatalogAutofillResult = ({
  String name,
  String? year,
  String? poster,
  String? catalogUrl,
  int? catalogId,
  int episodes,
  int durationMinutes,
  String source,
});

/// Снимок библиотеки, который ждёт своей очереди на запись.
class _PendingSave {
  _PendingSave(this.file, this.snapshot);
  final File file;
  Map<String, Object?> snapshot;
}

/// Готовит JSON и заменяет файл целиком. Работает в отдельном изоляте.
void _writeSnapshot(String path, Map<String, Object?> snapshot) {
  final target = File(path);
  target.parent.createSync(recursive: true);
  final temp = File('$path.tmp');
  temp.writeAsStringSync(jsonEncode(snapshot), flush: true);
  temp.renameSync(path);
}

// Вне класса, чтобы замыкание не утащило в изолят саму библиотеку.
Future<void> _writeInBackground(String path, Map<String, Object?> snapshot) =>
    Isolate.run(() => _writeSnapshot(path, snapshot));

class MobileLibrary extends ChangeNotifier {
  MobileLibrary(
    this.file, {
    SessionStorage? hubStorage,
    http.Client? hubHttpClient,
    this.persist = true,
  }) {
    _hub = LettHubSyncAdapter(
      storage:
          hubStorage ??
          LettListSecureStorage(deviceIdProvider: () => _profileDeviceId),
      httpClient: hubHttpClient,
      onSessionExpired: _onHubSessionExpired,
    );
  }

  File file;
  final bool persist;
  Directory get storageDirectory => file.parent;
  Directory get cacheDir => Directory('${file.parent.path}/cache/posters');
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6);
  late final LettHubSyncAdapter _hub;
  int _hubVersion = 0;
  int _hubAvatarRev = 0;
  Uint8List? _hubAvatarBytes;
  String? _hubOwner;
  String? _pendingHubName;
  bool _hubAuthInProgress = false;
  bool _mediaSyncInFlight = false;
  // Синхронизация картинок тяжёлая (чтение файлов, декодирование и пережатие),
  // поэтому она не идёт сразу после запуска и не повторяется каждые 45 с,
  // если список картинок не изменился.
  DateTime? _startedAt;
  DateTime? _mediaSyncAt;
  int? _mediaSyncSignature;
  // Картинки, которые уже пробовали пережать и не отправили (не влезли в квоту
  // или не сжались): ключ — uri, размер и время изменения файла.
  final Set<String> _mediaSkipped = {};
  Timer? _firstSync;
  Timer? _firstAlerts;
  Future<CatalogAutofillResult?> Function(String name, String kind)?
  lookupMetadataOverride;
  File get _hubAvatarFile => File('${file.parent.path}/cache/avatar.bin');
  Records _records = {};
  Records _baseline = {};
  // Разобранная запись помнит строку, из которой получена: после правки заново
  // разбираются только изменившиеся записи.
  final Map<String, (String, Fields)> _decodedCache = {};
  List<Fields>? _titlesCache;
  List<Fields>? _tasksCache;
  List<Fields>? _historyCache;
  String address = '';
  String remoteAddress = '';
  String _key = '';
  String get key => _key;
  String themeId = 'silver';
  String vibration = 'medium';
  bool railCentered = false;
  String language = 'ru';
  Locale get effectiveLocale => LettL10n.locale;
  Map<String, List<String>> _titleOrder = {};
  Map<String, List<String>> _collectionOrder = {};
  String _legacyProfileName = '';
  String _legacyProfileHandle = '';
  String get profileName =>
      _pendingHubName ??
      hubUser?.displayName ??
      _records[_profileNameKey] ??
      _legacyProfileName;
  String get profileHandle =>
      hubUser?.username ?? _records[_profileHandleKey] ?? _legacyProfileHandle;
  String _profileDeviceId = id();
  String _profileDeviceName = '';
  bool _profileIdPending = true;
  String get profileDeviceId => _profileDeviceId;
  String get profileDeviceName => _profileDeviceName.isNotEmpty
      ? _profileDeviceName
      : (Platform.isWindows ? Platform.localHostname : 'Android');
  List<Device>? _hubDevices;
  List<Device>? get hubDevices => hubConnected ? _hubDevices : null;
  String? syncError;
  String? storageError;
  String? activeTransport;
  bool busy = false;
  bool get hubConnected => _hub.connected;
  int hubSessionExpiry = 0;
  String get hubServerUrl => _hub.serverUrl;
  User? get hubUser => _hub.user;
  Uint8List? get profileAvatarBytes => hubConnected ? _hubAvatarBytes : null;
  int get profileAvatarRev => _hubAvatarRev;
  bool get connected =>
      hubConnected || _candidateEndpoints('/v1/library').isNotEmpty;
  bool get online => connected && lastSync != null && syncError == null;
  String get connectionStatus => !connected
      ? tr('Не подключено')
      : online
      ? tr('Онлайн')
      : syncError != null
      ? tr('Нет связи')
      : tr('Проверка…');
  DateTime? lastSync;
  Timer? _poll;
  Timer? _push;
  Future<void> _writes = Future.value();
  _PendingSave? _pendingSave;
  final ValueNotifier<int> _syncStatus = ValueNotifier(0);

  /// Для экранов, где видны ход синхронизации, её время и список устройств.
  /// Сама библиотека сообщает только об изменениях, заметных остальным экранам.
  late final Listenable withSyncStatus = Listenable.merge([this, _syncStatus]);
  int _config = 0;
  int get profileConnectionRevision => _config;
  String? _etag;
  bool _active = true;
  bool _disposed = false;

  Future<void> load() async {
    PosterCache.configure(cacheDir);
    LocalImageStore.configure(storageDirectory);
    if (await file.exists()) {
      final stored = fields(await file.readAsString());
      _records = normalize(_recordsFrom(stored['records']));
      _baseline = normalize(_recordsFrom(stored['baseline']));
      _invalidateDecodedCache();
      if (_migrateRatingCriteriaFromNotes()) {
        _invalidateDecodedCache();
        if (persist) {
          await _save();
        }
      }
      address = stored['address'] as String? ?? '';
      remoteAddress = stored['remoteAddress'] as String? ?? '';
      _key = stored['key'] as String? ?? '';
      _hubVersion = (stored['hubVersion'] as num?)?.toInt() ?? 0;
      _hubAvatarRev = (stored['hubAvatarRev'] as num?)?.toInt() ?? 0;
      _hubOwner = stored['hubOwner'] as String?;
      _pendingHubName = stored['pendingHubName'] as String?;
      themeId = stored['themeId'] as String? ?? 'silver';
      railCentered = stored['railCentered'] == true;
      vibration = LettHaptics.normalize(stored['vibration']);
      LettHaptics.level = vibration;
      language = switch (stored['language']) {
        'en' => 'en',
        'uk' => 'uk',
        'system' => 'system',
        _ => 'ru',
      };
      LettL10n.setLanguageMode(language);
      _titleOrder = _orderMapFrom(stored['titleOrder']);
      _collectionOrder = _orderMapFrom(stored['collectionOrder']);
      final profile = stored['profile'];
      if (profile is Map) {
        final name = profile['name'];
        final handle = profile['handle'];
        if (name is String) _legacyProfileName = name.trim();
        if (handle is String) _legacyProfileHandle = _cleanHandle(handle);
        final deviceName = profile['deviceName'];
        if (deviceName is String) _profileDeviceName = deviceName.trim();
        final device = profile['deviceId'];
        if (device is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(device)) {
          _profileDeviceId = device;
          _profileIdPending = false;
        }
      }
    } else {
      language = 'ru';
      LettL10n.setLanguageMode(language);
    }
    try {
      await _hub.init();
    } on PlatformException {
      syncError = tr('Защищённое хранилище LettID недоступно.');
    }
    if (hubConnected && persist && _hubAvatarRev > 0) {
      await _loadCachedAvatar();
    } else if (!hubConnected) {
      _hubAvatarBytes = null;
      _hubAvatarRev = 0;
    }
  }

  Future<void> _loadCachedAvatar() async {
    try {
      final avatarFile = _hubAvatarFile;
      if (!await avatarFile.exists()) {
        _hubAvatarRev = 0;
        return;
      }
      final bytes = await avatarFile.readAsBytes();
      if (AvatarValidator.detectMime(bytes) != null) {
        _hubAvatarBytes = bytes;
      } else {
        _hubAvatarBytes = null;
        _hubAvatarRev = 0;
        await _deleteCachedAvatar();
      }
    } on FileSystemException {
      _hubAvatarBytes = null;
      _hubAvatarRev = 0;
    }
  }

  Future<void> _writeCachedAvatar(Uint8List bytes) async {
    if (!persist) return;
    try {
      final avatarFile = _hubAvatarFile;
      await avatarFile.parent.create(recursive: true);
      final temp = File('${avatarFile.path}.tmp');
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(avatarFile.path);
    } on FileSystemException {
      // Cache failure is non-fatal; avatar remains in memory for this session.
    }
  }

  Future<void> _deleteCachedAvatar() async {
    if (!persist) return;
    try {
      final avatarFile = _hubAvatarFile;
      if (await avatarFile.exists()) {
        await avatarFile.delete();
      }
    } on FileSystemException {
      // Ignore best-effort cache cleanup failure.
    }
  }

  Future<bool> _refreshHubAvatar(int avatarRev, int config) async {
    if (avatarRev <= 0) {
      if (_hubAvatarBytes == null && _hubAvatarRev == 0) return false;
      _hubAvatarBytes = null;
      _hubAvatarRev = 0;
      await _deleteCachedAvatar();
      return true;
    }
    if (_hubAvatarBytes != null && _hubAvatarRev == avatarRev) {
      return false;
    }
    try {
      final res = await _hub.fetchAvatar(
        ifNoneMatchRev: (_hubAvatarBytes != null && _hubAvatarRev > 0)
            ? _hubAvatarRev
            : null,
      );
      if (_disposed || config != _config) return false;
      if (res.notFound) {
        final had = _hubAvatarBytes != null || _hubAvatarRev != 0;
        _hubAvatarBytes = null;
        _hubAvatarRev = 0;
        await _deleteCachedAvatar();
        return had;
      }
      if (res.notModified) {
        if (_hubAvatarRev != avatarRev) {
          _hubAvatarRev = avatarRev;
          return true;
        }
        return false;
      }
      final bytes = res.bytes;
      if (bytes != null && AvatarValidator.detectMime(bytes) != null) {
        _hubAvatarBytes = bytes;
        _hubAvatarRev = res.rev ?? avatarRev;
        await _writeCachedAvatar(bytes);
        return true;
      }
    } on ApiException {
      // Avatar fetch errors should never block library sync.
    }
    return false;
  }

  void _onHubSessionExpired() {
    _config++;
    hubSessionExpiry++;
    _hub.user = null;
    _hubVersion = 0;
    _hubAvatarBytes = null;
    _hubAvatarRev = 0;
    _hubDevices = null;
    unawaited(_deleteCachedAvatar());
    lastSync = null;
    activeTransport = null;
    syncError = tr('Сессия LettHub истекла. Войдите снова.');
    _notify();
  }

  Future<void> _finishHubAuth(Future<AuthSession> Function() action) async {
    if (_hubAuthInProgress || busy) {
      throw FormatException(tr('Дождись завершения текущей синхронизации.'));
    }
    _hubAuthInProgress = true;
    try {
      final session = await action();
      _config++;
      if (_hubOwner != null && _hubOwner != session.user.id) {
        await _hub.logout();
        throw FormatException(
          tr('Эта библиотека уже привязана к другому LettID.'),
        );
      }
      if (_hubOwner == null) {
        _hubOwner = session.user.id;
        _baseline = {};
        _hubVersion = 0;
      }
      _etag = null;
      lastSync = null;
      activeTransport = null;
      syncError = null;
      if (session.user.displayName.isNotEmpty) {
        _records.putIfAbsent(_profileNameKey, () => session.user.displayName);
      }
      if (session.user.username.isNotEmpty) {
        _records.putIfAbsent(_profileHandleKey, () => session.user.username);
      }
      await _save();
      _notify();
    } finally {
      _hubAuthInProgress = false;
    }
    await sync();
  }

  Future<void> loginLettHub({
    required String username,
    required String password,
    String? serverUrl,
  }) => _finishHubAuth(
    () => _hub.login(
      username: username,
      password: password,
      serverUrl: serverUrl,
    ),
  );

  Future<void> registerLettHub({
    required String username,
    required String password,
    String? displayName,
    String? serverUrl,
  }) => _finishHubAuth(
    () => _hub.register(
      username: username,
      password: password,
      displayName: displayName,
      serverUrl: serverUrl,
    ),
  );

  Future<void> pairLettHub({String? code, String? secret, String? serverUrl}) =>
      _finishHubAuth(
        () => _hub.redeemPair(code: code, secret: secret, serverUrl: serverUrl),
      );

  Future<void> disconnectLettHub() async {
    _config++;
    try {
      await _hub.logout();
    } on ApiException {
      // Clear local credentials even if server is temporarily unreachable.
    }
    _hubAvatarBytes = null;
    _hubAvatarRev = 0;
    _hubDevices = null;
    await _deleteCachedAvatar();
    lastSync = null;
    activeTransport = null;
    syncError = null;
    await _save();
    _notify();
  }

  static Map<String, List<String>> _orderMapFrom(Object? value) {
    if (value is! Map) return {};
    final out = <String, List<String>>{};
    for (final entry in value.entries) {
      if (entry.key is! String || entry.value is! List) continue;
      out[entry.key as String] = [
        for (final item in entry.value as List)
          if (item is String) item,
      ];
    }
    return out;
  }

  List<String> _decodeOrderRecord(String recordKey, List<String>? fallback) {
    final raw = _records[recordKey];
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return [for (final item in decoded) if (item is String) item];
        }
      } catch (_) {
        // Ignore malformed order record and fall back to local order map.
      }
    }
    return fallback ?? const [];
  }

  List<String> titleOrderFor(String section) =>
      _decodeOrderRecord('order/titles/$section', _titleOrder[section]);

  List<String> collectionOrderFor(String section) =>
      _decodeOrderRecord('order/collections/$section', _collectionOrder[section]);

  static List<String> _applyReorder(
    List<String> current,
    List<String> visible,
    String dragged,
    String target, {
    required bool after,
  }) {
    if (dragged == target) return current;
    final merged = <String>[
      for (final item in current)
        if (item.isNotEmpty || visible.contains(item)) item,
      for (final item in visible)
        if (!current.contains(item)) item,
    ];
    merged.remove(dragged);
    var insertAt = merged.indexOf(target);
    if (insertAt < 0) {
      merged.add(dragged);
    } else {
      if (after) insertAt += 1;
      merged.insert(insertAt.clamp(0, merged.length), dragged);
    }
    return merged;
  }

  void reorderTitle(
    String section,
    List<String> visibleIds,
    String draggedId,
    String targetId, {
    bool after = false,
  }) {
    if (draggedId == targetId) return;
    final next = _applyReorder(
      titleOrderFor(section),
      visibleIds,
      draggedId,
      targetId,
      after: after,
    );
    _titleOrder[section] = next;
    _records['order/titles/$section'] = jsonEncode(next);
    _changed();
  }

  void reorderCollection(
    String section,
    List<String> visibleNames,
    String draggedName,
    String targetName, {
    bool after = false,
  }) {
    if (draggedName == targetName) return;
    final next = _applyReorder(
      collectionOrderFor(section),
      visibleNames,
      draggedName,
      targetName,
      after: after,
    );
    _collectionOrder[section] = next;
    _records['order/collections/$section'] = jsonEncode(next);
    _changed();
  }

  void moveTitleToCollection(String titleId, String? collectionName) {
    final current = title(titleId);
    if (current == null) return;
    final normalized = (collectionName ?? '').trim();
    final updated = Map<String, dynamic>.of(current);
    if (normalized.isEmpty) {
      updated.remove('Collection');
    } else {
      updated['Collection'] = normalized;
    }
    putTitle(updated);
  }

  static Future<void> _copyDirectoryTree(Directory src, Directory dst) async {
    if (!await src.exists()) return;
    await dst.create(recursive: true);
    await for (final entity in src.list(recursive: false, followLinks: false)) {
      final name = entity.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .last;
      if (entity is File) {
        final target = File('${dst.path}/$name');
        if (!await target.exists()) {
          await entity.copy(target.path);
        }
      } else if (entity is Directory) {
        await _copyDirectoryTree(entity, Directory('${dst.path}/$name'));
      }
    }
  }

  Future<void> switchStorageDirectory(
    Directory nextDir, {
    required bool migrateCurrent,
    bool persistPointer = true,
    bool resetToDefault = false,
  }) async {
    await flush();
    final oldDir = storageDirectory;
    await nextDir.create(recursive: true);
    final nextLibraryFile = File('${nextDir.path}/library.json');

    if (migrateCurrent) {
      if (await file.exists()) {
        await file.copy(nextLibraryFile.path);
      }
      for (final folder in const ['covers', 'banners', 'posters', 'cache']) {
        await _copyDirectoryTree(
          Directory('${oldDir.path}/$folder'),
          Directory('${nextDir.path}/$folder'),
        );
      }
    }

    file = nextLibraryFile;
    PosterCache.configure(cacheDir);
    PosterCache.clearRam();
    LocalImageStore.configure(storageDirectory);

    if (persistPointer && Platform.isWindows) {
      try {
        await device.invokeMethod<bool>(
          'setStoragePath',
          resetToDefault ? '' : nextDir.path,
        );
      } on MissingPluginException {
        // Ignore on test hosts without Win32 runner.
      }
    }

    if (!migrateCurrent) {
      _records = {};
      _baseline = {};
      _invalidateDecodedCache();
      address = '';
      remoteAddress = '';
      _key = '';
      _hubVersion = 0;
      _hubAvatarRev = 0;
      _hubOwner = null;
      _pendingHubName = null;
      _etag = null;
      lastSync = null;
      activeTransport = null;
      _titleOrder = {};
      _collectionOrder = {};
      await load();
      _notify();
      return;
    }

    await _save();
    _notify();
  }

  static Records _recordsFrom(Object? value) =>
      value is Map ? value.cast<String, String>() : {};

  static String _cleanHandle(String handle) =>
      handle.trim().replaceFirst(RegExp(r'^@+'), '').trim();

  Future<void> setProfile(String? name, String? handle) async {
    final nextName = name?.trim();
    final nextHandle = handle == null ? null : _cleanHandle(handle);
    if (nextName != null && nextName != profileName) {
      _records[_profileNameKey] = nextName;
      if (hubConnected && nextName.isNotEmpty) _pendingHubName = nextName;
    }
    if (!hubConnected && nextHandle != null && nextHandle != profileHandle) {
      _records[_profileHandleKey] = nextHandle;
    }
    final saving = _save();
    _schedule();
    _notify();
    await saving;
  }

  Future<void> uploadProfileAvatar(Uint8List bytes) async {
    if (!hubConnected) {
      throw FormatException(tr('Сначала войди в аккаунт LettID.'));
    }
    if (AvatarValidator.detectMime(bytes) == null) {
      throw FormatException(tr('Нужен файл PNG или JPEG до 256 КиБ.'));
    }
    final rev = await _hub.uploadAvatar(bytes);
    if (_disposed) return;
    _hubAvatarBytes = bytes;
    _hubAvatarRev = rev;
    if (_hub.user case final currentUser?) {
      _hub.user = User(
        id: currentUser.id,
        username: currentUser.username,
        displayName: currentUser.displayName,
        avatarRev: rev,
        localSyncKey: currentUser.localSyncKey,
        createdAt: currentUser.createdAt,
        email: currentUser.email,
        emailVerifiedAt: currentUser.emailVerifiedAt,
      );
    }
    await _writeCachedAvatar(bytes);
    await _save();
    _notify();
  }

  Future<void> removeProfileAvatar() async {
    if (!hubConnected) {
      throw FormatException(tr('Сначала войди в аккаунт LettID.'));
    }
    await _hub.deleteAvatar();
    if (_disposed) return;
    _hubAvatarBytes = null;
    _hubAvatarRev = 0;
    if (_hub.user case final currentUser?) {
      _hub.user = User(
        id: currentUser.id,
        username: currentUser.username,
        displayName: currentUser.displayName,
        avatarRev: 0,
        localSyncKey: currentUser.localSyncKey,
        createdAt: currentUser.createdAt,
        email: currentUser.email,
        emailVerifiedAt: currentUser.emailVerifiedAt,
      );
    }
    await _deleteCachedAvatar();
    await _save();
    _notify();
  }

  Future<void> updateProfileAndDevice({
    required String displayName,
    required String deviceName,
  }) async {
    final nextName = displayName.trim();
    final nextDevice = deviceName.trim();
    if (nextName.isNotEmpty && nextName != profileName) {
      if (hubConnected) {
        await _hub.updateDisplayName(nextName);
        if (_disposed) return;
        _pendingHubName = null;
      }
      _records[_profileNameKey] = nextName;
    }
    if (nextDevice.isNotEmpty && nextDevice != _profileDeviceName) {
      _profileDeviceName = nextDevice;
      if (hubConnected) {
        await _hub.updateCurrentDevice(name: nextDevice);
        if (_disposed) return;
        await fetchHubDevices();
      }
    }
    await _save();
    _schedule();
    _notify();
  }

  Future<({String code, String secret, int expiresAt, String pairLink})>
  createLettHubPairOffer() async {
    final offer = await _hub.createPairCode();
    final pairLink = PairQrPayload(
      version: 2,
      vps: hubServerUrl,
      code: offer.code,
      secret: offer.secret,
      user: hubUser?.username,
      app: 'lettlist',
    ).toUri();
    return (
      code: offer.code,
      secret: offer.secret,
      expiresAt: offer.expiresAt,
      pairLink: pairLink,
    );
  }

  Future<List<Device>?> fetchHubDevices() async {
    if (!hubConnected) return null;
    final config = _config;
    try {
      final devs = await _hub.listDevices();
      if (_disposed || config != _config) return null;
      _hubDevices = devs;
      _notifySyncStatus();
      return devs;
    } on ApiException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> removeHubDevice(String deviceId) async {
    if (!hubConnected) return;
    await _hub.revokeDevice(deviceId);
    if (_disposed) return;
    if (_hubDevices != null) {
      _hubDevices = [
        for (final d in _hubDevices!)
          if (d.id != deviceId) d,
      ];
    }
    _notify();
  }

  Future<List<({String id, String platform})>?> profileDevices() async {
    final config = _config;
    if (hubConnected) {
      final devs = await fetchHubDevices();
      if (devs == null) return null;
      return [for (final d in devs) (id: d.id, platform: d.platform)];
    }
    for (final (_, uri) in _candidateEndpoints('/v1/devices')) {
      try {
        final response = await _request(uri, 'GET', _key);
        final body = await readBody(response);
        if (_disposed || config != _config) return null;
        if (response.statusCode != 200) continue;
        final entries = fields(body)['devices'];
        if (entries is! List) continue;
        return [
          for (final entry in entries)
            if (entry is Map &&
                entry['id'] is String &&
                (entry['platform'] == 'android' ||
                    entry['platform'] == 'windows'))
              (
                id: entry['id'] as String,
                platform: entry['platform'] as String,
              ),
        ];
      } on IOException {
        continue;
      } on TimeoutException {
        continue;
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  void start() {
    _startedAt ??= DateTime.now();
    _poll ??= Timer.periodic(const Duration(seconds: 45), (_) {
      if (_active) unawaited(sync());
    });
    // Первая синхронизация — чуть позже первого кадра, чтобы запуск (особенно
    // сразу после включения ПК) не делил CPU, диск и сеть с отрисовкой.
    _firstSync ??= Timer(const Duration(milliseconds: 1500), () {
      if (!_disposed) unawaited(sync());
    });
    _firstAlerts ??= Timer(const Duration(seconds: 3), () {
      if (!_disposed) unawaited(_alerts());
    });
  }

  void active(bool active) {
    if (!active) _commitDrafts();
    _active = active;
    if (active) {
      unawaited(sync());
      unawaited(_alerts());
    }
  }

  Future<void> configure(
    String address,
    String key, {
    String remoteAddress = '',
  }) async {
    final next = address.trim();
    final nextRemote = remoteAddress.trim();
    final secret = key.trim();
    if (_hubOwner != null) {
      throw FormatException(
        tr('Эта библиотека синхронизируется через LettID.'),
      );
    }
    if (next.isEmpty && nextRemote.isEmpty) {
      throw FormatException(tr('Укажи хотя бы один адрес HTTP(S) моста.'));
    }
    if ((next.isNotEmpty &&
            (endpoint(next) == null || !isLocalBridgeAddress(next))) ||
        (nextRemote.isNotEmpty &&
            (endpoint(nextRemote) == null ||
                !isLocalBridgeAddress(nextRemote))) ||
        !RegExp(r'^[!-~]{24,512}$').hasMatch(secret)) {
      throw FormatException(
        tr('Укажи адрес моста в локальной сети и ключ без пробелов.'),
      );
    }
    if (this.address != next ||
        this.remoteAddress != nextRemote ||
        _key != secret) {
      _config++;
      _etag = null;
      this.address = next;
      this.remoteAddress = nextRemote;
      _key = secret;
      _baseline = {};
      lastSync = null;
      activeTransport = null;
      await _save();
    }
    await sync();
  }

  Future<void> disconnect() async {
    if (_hubOwner != null || hubConnected) {
      await disconnectLettHub();
      return;
    }
    _config++;
    _etag = null;
    _hubVersion = 0;
    _hubAvatarBytes = null;
    _hubAvatarRev = 0;
    _hubDevices = null;
    await _deleteCachedAvatar();
    address = '';
    remoteAddress = '';
    _key = '';
    _baseline = {};
    _hubAvatarBytes = null;
    _hubAvatarRev = 0;
    _hubDevices = null;
    await _deleteCachedAvatar();
    lastSync = null;
    activeTransport = null;
    syncError = null;
    await _save();
    _notify();
  }

  List<(String label, Uri uri)> _candidateEndpoints(String route) {
    final list = <(String, Uri)>[];
    final seen = <String>{};
    void addCandidate(String label, String raw) {
      if (_hubOwner != null || !isLocalBridgeAddress(raw)) return;
      final uri = endpointFor(raw, route);
      if (uri == null) return;
      final normalized = uri.toString();
      if (seen.add(normalized)) list.add((label, uri));
    }

    addCandidate('Дома', address);
    addCandidate('Вне дома', remoteAddress);
    return list;
  }

  String exportBridgeLink() {
    final params = <String, String>{
      if (address.trim().isNotEmpty) 'local': address.trim(),
      if (remoteAddress.trim().isNotEmpty) 'remote': remoteAddress.trim(),
      if (_key.trim().isNotEmpty) 'key': _key.trim(),
    };
    return Uri(
      scheme: 'lettlist',
      host: 'bridge',
      queryParameters: params.isEmpty ? null : params,
    ).toString();
  }

  static ({String local, String remote, String key})? parseBridgeLink(
    String raw,
  ) => _parseBridgeLink(raw);

  Future<HttpClientResponse> _requestJson(
    Uri uri,
    String method, {
    String? key,
    Map<String, Object?>? body,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final request = await _client.openUrl(method, uri).timeout(timeout);
    request.followRedirects = false;
    if (key != null && key.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    }
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    return request.close().timeout(timeout);
  }

  Future<({String code, int expiresIn})> createPairCode() async {
    final candidates = _candidateEndpoints('/v1/pair');
    if (candidates.isEmpty || _key.isEmpty) {
      throw FormatException(tr('Сначала подключи мост LettList.'));
    }
    FormatException? lastFormatError;
    for (var i = 0; i < candidates.length; i++) {
      final (label, uri) = candidates[i];
      final hasFallback = i < candidates.length - 1;
      final timeout = hasFallback
          ? const Duration(seconds: 3)
          : const Duration(seconds: 8);
      try {
        final response = await _requestJson(
          uri,
          'POST',
          key: _key,
          body: {'local': address, 'remote': remoteAddress},
          timeout: timeout,
        );
        final body = await readBody(response, timeout: timeout);
        if (response.statusCode == 401) {
          throw FormatException(tr('Мост отклонил ключ подключения.'));
        }
        if (response.statusCode == 404) {
          throw FormatException(
            tr('Этот мост не поддерживает подключение по коду.'),
          );
        }
        if (response.statusCode != 200 && response.statusCode != 201) {
          throw HttpException('HTTP ${response.statusCode}');
        }
        final data = fields(body);
        final code = (data['code'] as String? ?? '').trim();
        final expiresIn =
            (data['expiresIn'] as num?)?.toInt() ??
            (data['expires_in'] as num?)?.toInt() ??
            300;
        if (code.isEmpty) {
          throw FormatException(tr('Сервер не вернул код подключения.'));
        }
        activeTransport = label;
        _notify();
        return (code: code, expiresIn: expiresIn);
      } on FormatException catch (error) {
        lastFormatError = error;
        if (!hasFallback) rethrow;
      } catch (_) {
        if (!hasFallback) {
          if (lastFormatError != null) throw lastFormatError;
          throw FormatException(
            tr('Не удалось связаться с мостом для создания кода.'),
          );
        }
      }
    }
    if (lastFormatError != null) throw lastFormatError;
    throw FormatException(
      tr('Не удалось связаться с мостом для создания кода.'),
    );
  }

  Future<void> connectWithCode(String serverAddress, String code) async {
    var trimmedServer = serverAddress.trim();
    if (trimmedServer.isNotEmpty && !trimmedServer.contains('://')) {
      trimmedServer = 'http://$trimmedServer';
    }
    final uri = endpointFor(trimmedServer, '/v1/pair/redeem');
    if (uri == null) {
      throw FormatException(tr('Укажи корректный адрес сервера моста.'));
    }
    final cleanCode = code.replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^[0-9]{6}$').hasMatch(cleanCode)) {
      throw FormatException(tr('Введи 6-значный код подключения.'));
    }
    late final HttpClientResponse response;
    late final String body;
    try {
      response = await _requestJson(
        uri,
        'POST',
        body: {'code': cleanCode},
        timeout: const Duration(seconds: 8),
      );
      body = await readBody(response);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw FormatException(
        tr('Не удалось связаться с мостом по этому адресу.'),
      );
    }
    if (response.statusCode == 400 ||
        response.statusCode == 404 ||
        response.statusCode == 410) {
      throw FormatException(
        tr('Код недействителен, уже использован или истёк.'),
      );
    }
    if (response.statusCode == 429) {
      throw FormatException(tr('Слишком много попыток. Попробуй позже.'));
    }
    if (response.statusCode != 200) {
      throw FormatException(trHttpErrorStatus(response.statusCode));
    }
    final data = fields(body);
    final redeemedKey = (data['key'] as String? ?? '').trim();
    final rawLocal = (data['local'] as String? ?? '').trim();
    final rawRemote = (data['remote'] as String? ?? '').trim();
    final local = rawLocal.isNotEmpty && endpoint(rawLocal) != null
        ? rawLocal
        : '';
    final remote = rawRemote.isNotEmpty && endpoint(rawRemote) != null
        ? rawRemote
        : '';
    if (redeemedKey.isEmpty) {
      throw FormatException(tr('Сервер не вернул ключ моста.'));
    }
    final isLocal = isLocalBridgeAddress(trimmedServer);
    final nextLocal = local.isNotEmpty ? local : (isLocal ? trimmedServer : '');
    final nextRemote = remote.isNotEmpty
        ? remote
        : (isLocal ? '' : trimmedServer);
    await configure(nextLocal, redeemedKey, remoteAddress: nextRemote);
  }

  Future<HttpClientResponse> _request(
    Uri uri,
    String method,
    String key, {
    String? etag,
    String? cacheTag,
    Records? records,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final request = await _client.openUrl(method, uri).timeout(timeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    request.headers.set('X-LettList-Device', _profileDeviceId);
    request.headers.set('X-LettList-Platform', 'android');
    if (etag != null) request.headers.set(HttpHeaders.ifMatchHeader, etag);
    if (cacheTag != null) {
      request.headers.set(HttpHeaders.ifNoneMatchHeader, cacheTag);
    }
    if (records != null) {
      final body = utf8.encode(jsonEncode({'records': records}));
      request.headers.contentType = ContentType.json;
      request.contentLength = body.length;
      request.add(body);
    }
    return request.close().timeout(timeout);
  }

  Future<void> sync() async {
    if (_disposed || busy || _hubAuthInProgress) return;
    final config = _config;
    if (hubConnected) {
      await _syncLettHub(config);
      return;
    }
    final candidates = _candidateEndpoints('/v1/library');
    if (candidates.isEmpty) return;
    final key = _key;
    final before = _visibleSyncState;
    busy = true;
    syncError = null;
    _notifySyncStatus();
    try {
      String? winnerLabel;
      Uri? winnerUri;
      HttpClientResponse? firstResponse;
      String? firstBody;
      FormatException? lastFormatError;
      Object? lastNetworkError;

      for (var i = 0; i < candidates.length; i++) {
        final (label, uri) = candidates[i];
        final hasFallback = i < candidates.length - 1;
        final attemptTimeout = hasFallback
            ? const Duration(seconds: 3)
            : const Duration(seconds: 8);
        try {
          final cached = mapEquals(_baseline, _records) ? _etag : null;
          final response = await _request(
            uri,
            'GET',
            key,
            cacheTag: cached,
            timeout: attemptTimeout,
          );
          final body = await readBody(response, timeout: attemptTimeout);
          if (_disposed || config != _config) return;
          if (response.statusCode != 304) {
            _check(response.statusCode);
            final tag = response.headers.value(HttpHeaders.etagHeader);
            final incoming = fields(body)['records'];
            if (tag == null || incoming is! Map) {
              throw FormatException(
                tr('Сервер не ответил как мост LettList.'),
              );
            }
          }
          winnerLabel = label;
          winnerUri = uri;
          firstResponse = response;
          firstBody = body;
          break;
        } on FormatException catch (error) {
          lastFormatError = error;
          if (!hasFallback) rethrow;
        } catch (error) {
          lastNetworkError = error;
          if (!hasFallback && lastFormatError == null) rethrow;
        }
      }

      if (winnerUri == null || firstResponse == null || firstBody == null) {
        if (lastFormatError != null) throw lastFormatError;
        throw lastNetworkError ?? SocketException(tr('Мост недоступен.'));
      }

      for (var attempt = 0; attempt < 4; attempt++) {
        late final HttpClientResponse response;
        late final String body;
        if (attempt == 0) {
          response = firstResponse;
          body = firstBody;
        } else {
          final cached = mapEquals(_baseline, _records) ? _etag : null;
          response = await _request(winnerUri, 'GET', key, cacheTag: cached);
          body = await readBody(response);
        }
        if (_disposed || config != _config) return;
        if (response.statusCode == 304) {
          activeTransport = winnerLabel;
          lastSync = DateTime.now();
          if (!mapEquals(_baseline, _records)) _schedule();
          return;
        }
        _check(response.statusCode);
        final tag = response.headers.value(HttpHeaders.etagHeader);
        final incoming = fields(body)['records'];
        if (tag == null || incoming is! Map) {
          throw FormatException(tr('Сервер не ответил как мост LettList.'));
        }
        if (_disposed || config != _config) return;
        final remote = normalize(_recordsFrom(incoming));
        final sent = Map<String, String>.of(_records);
        final next = merge(_baseline, sent, remote);
        if (profileName.isNotEmpty) {
          next.putIfAbsent(_profileNameKey, () => profileName);
        }
        if (profileHandle.isNotEmpty) {
          next.putIfAbsent(_profileHandleKey, () => profileHandle);
        }
        final published = !mapEquals(next, remote);
        if (published) {
          final written = await _request(
            winnerUri,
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
        _invalidateDecodedCache();
        _etag = published ? null : tag;
        activeTransport = winnerLabel;
        lastSync = DateTime.now();
        if (changed) _notify();
        if (changed || checkpoint || _profileIdPending) await _save();
        if (changed) unawaited(_alerts());
        if (!mapEquals(visible, next)) _schedule();
        return;
      }
      syncError = tr('Мост занят другим устройством. Повторим синхронизацию.');
    } on FormatException catch (error) {
      if (config == _config) syncError = error.message;
    } catch (_) {
      if (config == _config) {
        syncError = tr('Мост недоступен. Изменения сохранены на телефоне.');
      }
    } finally {
      busy = false;
      if (config != _config) _schedule();
      _notifyAfterSync(before);
    }
  }

  Future<void> _syncLettHub(int config) async {
    final before = _visibleSyncState;
    busy = true;
    syncError = null;
    _notifySyncStatus();
    try {
      final profile = await _hub.fetchProfile();
      if (_disposed || config != _config) return;
      if (_hubOwner != null && _hubOwner != profile.id) {
        await _hub.logout();
        throw FormatException(
          tr('Эта библиотека привязана к другому LettID.'),
        );
      }
      if (_hubOwner == null) {
        _hubOwner = profile.id;
        _baseline = {};
        _hubVersion = 0;
        await _save();
      }
      if (_pendingHubName case final name?) {
        await _hub.updateDisplayName(name);
        if (_disposed || config != _config) return;
        if (_pendingHubName == name) _pendingHubName = null;
        await _save();
      }
      final avatarChanged = await _refreshHubAvatar(profile.avatarRev, config);
      if (_disposed || config != _config) return;
      if (avatarChanged) {
        await _save();
        _notify();
      }
      unawaited(fetchHubDevices());
      var sent = Map<String, String>.of(_records);
      final outcome = await _hub.syncRecords(
        cachedVersion: _hubVersion,
        canUseNotModified: mapEquals(_baseline, _records),
        buildNext: (rawRemote) {
          final remote = normalize(rawRemote);
          sent = Map<String, String>.of(_records);
          final next = merge(_baseline, sent, remote);
          if (profileName.isNotEmpty) {
            next.putIfAbsent(_profileNameKey, () => profileName);
          }
          if (profileHandle.isNotEmpty) {
            next.putIfAbsent(_profileHandleKey, () => profileHandle);
          }
          return next;
        },
      );
      if (_disposed || config != _config) return;
      if (outcome.notModified) {
        activeTransport = 'LettHub';
        lastSync = DateTime.now();
        await _syncLocalImages(config);
        if (_disposed || config != _config) return;
        if (!mapEquals(_baseline, _records)) _schedule();
        return;
      }
      final next = outcome.finalRecords!;
      final visible = merge(sent, _records, next);
      final changed = !mapEquals(_records, visible);
      final checkpoint =
          !mapEquals(_baseline, next) || _hubVersion != outcome.version;
      _records = visible;
      _baseline = next;
      _invalidateDecodedCache();
      _hubVersion = outcome.version;
      activeTransport = 'LettHub';
      lastSync = DateTime.now();
      if (changed || checkpoint || _profileIdPending) await _save();
      if (changed) {
        unawaited(_alerts());
        _notify();
      }
      await _syncLocalImages(config);
      if (_disposed || config != _config) return;
      if (!mapEquals(visible, next)) _schedule();
    } on ApiException catch (e) {
      if (config == _config) {
        syncError = e.code == 'conflict'
            ? tr('Мост занят другим устройством. Повторим синхронизацию.')
            : e.localizedMessage;
      }
    } on FormatException catch (error) {
      if (config == _config) syncError = error.message;
    } catch (_) {
      if (config == _config) {
        syncError = tr(
          'Сервер LettHub недоступен. Изменения сохранены на телефоне.',
        );
      }
    } finally {
      busy = false;
      if (config != _config) _schedule();
      _notifyAfterSync(before);
    }
  }

  ({Set<String> banners, Set<String> activeCovers, Set<String> archiveCovers})
  _collectReferencedLocalUris() {
    final banners = <String>{};
    final activeCovers = <String>{};
    final archiveCovers = <String>{};
    void collect(Object? raw, {required bool isArchive}) {
      if (raw is! String) return;
      final url = raw.trim();
      if (!LocalImageStore.isLocalUri(url)) return;
      if (url.startsWith('local://banners/')) {
        banners.add(url);
      } else if (url.startsWith('local://covers/')) {
        if (isArchive) {
          archiveCovers.add(url);
        } else {
          activeCovers.add(url);
        }
      }
    }

    for (final entry in _records.entries) {
      final isTask = entry.key.startsWith('task/');
      final isTitle = !isTask && entry.key.startsWith('title/');
      if (!isTask && !isTitle) continue;
      final Fields m;
      try {
        m = _decode(entry.key, entry.value);
      } on Object {
        continue;
      }
      if (isTask) {
        collect(m['CoverUrl'], isArchive: false);
      } else {
        final titleId = entry.key.substring('title/'.length);
        final isArchive = status(titleId) == 'done';
        collect(m['Poster'], isArchive: isArchive);
        collect(m['Backdrop'], isArchive: isArchive);
      }
    }
    archiveCovers.removeAll(activeCovers);
    return (
      banners: banners,
      activeCovers: activeCovers,
      archiveCovers: archiveCovers,
    );
  }

  Future<void> _syncLocalImages(int config) async {
    if (_mediaSyncInFlight || _disposed || config != _config || !_hub.connected) {
      return;
    }
    final started = _startedAt;
    if (started != null &&
        DateTime.now().difference(started) < const Duration(seconds: 20)) {
      return; // подхватит следующий проход синхронизации
    }
    final refs = _collectReferencedLocalUris();
    if (refs.banners.isEmpty &&
        refs.activeCovers.isEmpty &&
        refs.archiveCovers.isEmpty) {
      return;
    }
    final signature = Object.hashAllUnordered([
      ...refs.banners.map((u) => 'b$u'),
      ...refs.activeCovers.map((u) => 'a$u'),
      ...refs.archiveCovers.map((u) => 'c$u'),
    ]);
    // Скачивание недостающих картинок дешёвое и идёт каждый проход, а отправка
    // (с пережатием) — только если список картинок изменился или раз в 15 мин.
    final last = _mediaSyncAt;
    final uploadsDue =
        last == null ||
        signature != _mediaSyncSignature ||
        DateTime.now().difference(last) >= const Duration(minutes: 15);

    const priorityQuotaCeiling = 26 * 1024 * 1024;
    const archiveQuotaCeiling = 20 * 1024 * 1024;
    const maxArchiveCoversPerPass = 24;
    const orphanGraceMs = 10 * 60 * 1000;

    _mediaSyncInFlight = true;
    try {
      final docs = await _hub.listDocs();
      if (_disposed || config != _config) return;
      final remoteByName = <String, DocInfo>{for (final d in docs) d.name: d};
      var totalUsed = docs.fold<int>(0, (sum, d) => sum + d.size);

      Future<void> syncDownloads(Set<String> uris, {int? maxCount}) async {
        final sorted = uris.toList()
          ..sort((a, b) {
            final docA = LocalImageStore.docNameForUri(a);
            final docB = LocalImageStore.docNameForUri(b);
            final tsA = docA != null ? (remoteByName[docA]?.updatedAt ?? 0) : 0;
            final tsB = docB != null ? (remoteByName[docB]?.updatedAt ?? 0) : 0;
            final cmp = tsB.compareTo(tsA);
            return cmp != 0 ? cmp : a.compareTo(b);
          });
        var downloads = 0;
        for (final uri in sorted) {
          if (_disposed || config != _config) return;
          if (maxCount != null && downloads >= maxCount) break;
          if (LocalImageStore.resolveExisting(uri, root: storageDirectory) !=
              null) {
            continue;
          }
          final docName = LocalImageStore.docNameForUri(uri);
          if (docName == null || !remoteByName.containsKey(docName)) continue;
          downloads++;
          final bytes = await _hub.downloadLocalImage(docName);
          if (_disposed || config != _config) return;
          if (bytes != null) {
            await LocalImageStore.writeSyncedBytes(
              uri,
              bytes,
              root: storageDirectory,
            );
            if (_disposed || config != _config) return;
          }
        }
      }

      Future<void> syncUploads(
        Set<String> uris, {
        required String bucket,
        required int quotaCeiling,
        int? maxCount,
      }) async {
        if (!uploadsDue) return;
        final filesByUri = <String, File>{};
        final mtimes = <String, int>{};
        for (final uri in uris) {
          final docName = LocalImageStore.docNameForUri(uri);
          if (docName == null || remoteByName.containsKey(docName)) continue;
          final file = LocalImageStore.resolveExisting(
            uri,
            root: storageDirectory,
          );
          if (file == null) continue;
          filesByUri[uri] = file;
          try {
            mtimes[uri] = file.lastModifiedSync().millisecondsSinceEpoch;
          } catch (_) {
            mtimes[uri] = 0;
          }
        }
        final sorted = filesByUri.keys.toList()
          ..sort((a, b) {
            final cmp = (mtimes[b] ?? 0).compareTo(mtimes[a] ?? 0);
            return cmp != 0 ? cmp : a.compareTo(b);
          });
        var uploads = 0;
        for (final uri in sorted) {
          if (_disposed || config != _config) return;
          if (maxCount != null && uploads >= maxCount) break;
          if (totalUsed >= quotaCeiling) break;
          final docName = LocalImageStore.docNameForUri(uri);
          if (docName == null || remoteByName.containsKey(docName)) continue;
          final file = filesByUri[uri]!;
          int size;
          try {
            size = file.lengthSync();
          } catch (_) {
            continue;
          }
          final skipKey = '$uri|$size|${mtimes[uri] ?? 0}';
          if (_mediaSkipped.contains(skipKey)) continue;
          final raw = await file.readAsBytes();
          if (_disposed || config != _config) return;
          final optimized = await LocalImageStore.optimizeBytes(
            raw,
            bucket: bucket,
          );
          if (_disposed || config != _config) return;
          if (optimized == null) {
            _mediaSkipped.add(skipKey);
            continue;
          }
          final est = (optimized.length * 4 ~/ 3) + 160;
          if (totalUsed + est > quotaCeiling) {
            _mediaSkipped.add(skipKey);
            continue;
          }
          final mime =
              LocalImageStore.mimeForExtension(
                LocalImageStore.detectExtension(optimized),
              ) ??
              'image/png';
          uploads++;
          final ok = await _hub.uploadLocalImage(
            docName: docName,
            uri: uri,
            bytes: optimized,
            mime: mime,
          );
          if (_disposed || config != _config) return;
          if (ok) {
            totalUsed += est;
            remoteByName[docName] = DocInfo(
              name: docName,
              version: 1,
              size: est,
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            );
          }
        }
      }

      // Phase A: Banners (unthrottled, priorityQuotaCeiling).
      await syncDownloads(refs.banners);
      if (_disposed || config != _config) return;
      await syncUploads(
        refs.banners,
        bucket: 'banners',
        quotaCeiling: priorityQuotaCeiling,
      );
      if (_disposed || config != _config) return;

      // Phase B: Active covers (watching/planned — unthrottled, priorityQuotaCeiling).
      await syncDownloads(refs.activeCovers);
      if (_disposed || config != _config) return;
      await syncUploads(
        refs.activeCovers,
        bucket: 'covers',
        quotaCeiling: priorityQuotaCeiling,
      );
      if (_disposed || config != _config) return;

      // Phase C: Archive covers (done — throttled per pass, archiveQuotaCeiling).
      await syncDownloads(refs.archiveCovers, maxCount: maxArchiveCoversPerPass);
      if (_disposed || config != _config) return;
      await syncUploads(
        refs.archiveCovers,
        bucket: 'covers',
        quotaCeiling: archiveQuotaCeiling,
        maxCount: maxArchiveCoversPerPass,
      );
      if (_disposed || config != _config) return;

      // Phase D: Safe Orphan GC.
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final doc in docs) {
        if (_disposed || config != _config) return;
        final uri = LocalImageStore.uriFromDocName(doc.name);
        if (uri == null) continue;
        if (refs.banners.contains(uri) ||
            refs.activeCovers.contains(uri) ||
            refs.archiveCovers.contains(uri)) {
          continue;
        }
        if (nowMs - doc.updatedAt <= orphanGraceMs) continue;
        await _hub.deleteDocQuietly(doc.name, doc.version);
        if (_disposed || config != _config) return;
      }
      if (uploadsDue) {
        _mediaSyncAt = DateTime.now();
        _mediaSyncSignature = signature;
      }
    } catch (_) {
      /* media sync is non-fatal */
    } finally {
      _mediaSyncInFlight = false;
    }
  }

  static void _check(int status) {
    if (status == 401) {
      throw FormatException(tr('Мост отклонил ключ подключения.'));
    }
    if (status != 200 && status != 204) throw HttpException('HTTP $status');
  }

  static Future<String> readBody(
    HttpClientResponse response, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      if (buffer.length + chunk.length > 16 * 1024 * 1024) {
        throw FormatException(tr('Список слишком велик.'));
      }
      buffer.add(chunk);
    }
    return utf8.decode(buffer.takeBytes());
  }

  void _invalidateDecodedCache() {
    if (_decodedCache.length > _records.length) {
      _decodedCache.removeWhere((key, _) => !_records.containsKey(key));
    }
    _titlesCache = null;
    _tasksCache = null;
    _historyCache = null;
  }

  Fields? _get(String key) {
    final value = _records[key];
    return value == null ? null : _decode(key, value);
  }

  Fields _decode(String key, String value) {
    final cached = _decodedCache[key];
    if (cached != null && cached.$1 == value) return cached.$2;
    final decoded = fields(value);
    _decodedCache[key] = (value, decoded);
    return decoded;
  }

  List<Fields> _ofCached(String prefix) {
    final result = <Fields>[];
    for (final entry in _records.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      result.add(_decode(entry.key, entry.value));
    }
    return result;
  }

  List<Fields> get titles => List<Fields>.of(_titlesCache ??= _ofCached('title/'));
  List<Fields> get tasks => List<Fields>.of(_tasksCache ??= _ofCached('task/'));
  List<Fields> get history =>
      List<Fields>.of(_historyCache ??= _ofCached('event/'));
  Fields? title(String id) => _get('title/$id');
  Fields? task(String id) => _get('task/$id');
  String status(String id) => _records['status/$id'] ?? 'planned';
  bool watched(String id, String episode) =>
      _records.containsKey('mark/$id/$episode');
  List<Fields> episodes(Fields title) =>
      (title['Episodes'] as List? ?? []).cast<Fields>();

  List<Fields> watchParts(Fields title) =>
      (title['WatchParts'] as List?)
          ?.whereType<Map>()
          .map((entry) => entry.cast<String, dynamic>())
          .toList() ??
      const [];

  Fields? watchPart(Fields title, int season) {
    for (final part in watchParts(title)) {
      if ((part['Season'] as num?)?.toInt() == season) return part;
    }
    return null;
  }

  List<Fields> releasedEpisodes(Fields title) => [
    for (final episode in episodes(title))
      if (watchPart(title, (episode['Season'] as num).toInt()) case final part?)
        if ((episode['Number'] as num).toInt() <=
            ((part['Released'] as num?)?.toInt() ?? 0))
          episode
        else
          ...[]
      else
        episode,
  ];

  List<Fields> requiredEpisodes(Fields title) => [
    for (final episode in releasedEpisodes(title))
      if (watchPart(title, (episode['Season'] as num).toInt())?['Required'] !=
          false)
        episode,
  ];

  int releasedCount(Fields title) {
    final eps = title['Episodes'];
    if (eps is! List || eps.isEmpty) return 0;
    return requiredEpisodes(title).length;
  }

  int seen(Fields title) {
    final eps = title['Episodes'];
    if (eps is! List || eps.isEmpty) return 0;
    return requiredEpisodes(title)
        .where((e) => watched(title['Id'], e['Key']))
        .length;
  }

  bool waitsForRelease(Fields title) => watchParts(title).any((part) {
    if (part['Required'] == false) return false;
    final total = (part['Total'] as num?)?.toInt() ?? 0;
    final released = (part['Released'] as num?)?.toInt() ?? 0;
    final airing = part['Airing'] == true;
    return total > released || (total == 0 && airing);
  });

  int plannedCount(Fields title) {
    var extra = 0;
    for (final part in watchParts(title)) {
      if (part['Required'] == false) continue;
      final total = (part['Total'] as num?)?.toInt() ?? 0;
      final released = (part['Released'] as num?)?.toInt() ?? 0;
      extra += max(0, total - released);
    }
    return releasedCount(title) + extra;
  }

  String? releaseSummary(Fields title) {
    if (!waitsForRelease(title)) return null;
    final hasUnknownTotal = watchParts(title).any(
      (part) =>
          part['Required'] != false &&
          part['Airing'] == true &&
          ((part['Total'] as num?)?.toInt() ?? 0) == 0,
    );
    if (hasUnknownTotal) {
      return trReleaseCountOngoing(releasedCount(title));
    }
    return trReleaseCountFinite(releasedCount(title), plannedCount(title));
  }

  Fields? next(Fields title) {
    for (final episode in requiredEpisodes(title)) {
      if (!watched(title['Id'], episode['Key'])) return episode;
    }
    return null;
  }

  String seasonLabel(Fields title, int season) {
    final part = watchPart(title, season);
    if (part != null) {
      final name = (part['Name'] as String?)?.trim();
      final kind = (part['Kind'] as String?)?.trim();
      final base = (name != null && name.isNotEmpty)
          ? name
          : (kind != null && kind.isNotEmpty)
          ? tr(kind)
          : trSeasonLabel(season);
      return part['Required'] == false
          ? trOptionalPart(base)
          : base;
    }
    return season == 0
        ? tr('Фильм')
        : season >= 1900
        ? '$season'
        : trSeasonLabel(season);
  }

  void setTheme(String id) {
    if (themeId == id) return;
    themeId = id;
    unawaited(_save());
    _notify();
  }

  void setLanguage(String value) {
    final next = switch (value) {
      'en' || 'uk' || 'ru' || 'system' => value,
      _ => 'ru',
    };
    if (language == next && LettL10n.mode == next) return;
    language = next;
    LettL10n.setLanguageMode(next);
    unawaited(_save());
    _notify();
  }

  void setVibration(String value) {
    final next = LettHaptics.normalize(value);
    if (vibration == next) return;
    vibration = next;
    LettHaptics.level = next;
    unawaited(_save());
    _notify();
  }

  void setRailCentered(bool centered) {
    if (railCentered == centered) return;
    railCentered = centered;
    unawaited(_save());
    _notify();
  }

  void putTitle(Fields title) {
    _records["title/${title['Id']}"] = pack(title);
    _records.putIfAbsent("status/${title['Id']}", () => 'planned');
    _changed(alerts: (title['SequelDate'] as int? ?? 0) > 0);
  }

  void putTitleWithStatus(Fields title, String state) {
    _records["title/${title['Id']}"] = pack(title);
    _records["status/${title['Id']}"] = state;
    _changed(alerts: (title['SequelDate'] as int? ?? 0) > 0);
  }

  void setWatchedDate(String titleId, String? watchedDate) {
    final current = title(titleId);
    if (current == null) return;
    final trimmed = watchedDate?.trim();
    final next = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    if (current['WatchedDate'] == next &&
        (current.containsKey('WatchedDate') == (next != null))) {
      return;
    }
    final updated = Map<String, dynamic>.of(current);
    if (next == null) {
      updated.remove('WatchedDate');
    } else {
      updated['WatchedDate'] = next;
    }
    _records['title/$titleId'] = pack(updated);
    _changed();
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
    _records['title/$titleId'] = pack({...current, 'SequelDate': sequelTicks});
    _changed(alerts: true);
  }

  double? titleRating(Fields title) {
    final raw = title['Rating'];
    if (raw is! num || raw.isNaN || !raw.isFinite) return null;
    return (raw.clamp(0.0, 10.0) * 10).round() / 10.0;
  }

  static double? averageRatingCriteria(Map<String, double> criteria) {
    if (criteria.isEmpty) return null;
    var sum = 0.0;
    for (final v in criteria.values) {
      sum += v;
    }
    return (((sum / criteria.length).clamp(0.0, 10.0)) * 10).round() / 10.0;
  }

  Map<String, double> titleRatingCriteria(Fields title) {
    final raw = title['RatingCriteria'];
    final out = <String, double>{};
    void read(Object? k, Object? v) {
      if (k is! String || !_ratingCriterionKeys.contains(k)) return;
      if (v is! num || v.isNaN || !v.isFinite) return;
      out[k] = (v.clamp(0.0, 10.0) * 10).round() / 10.0;
    }

    if (raw is Map) raw.forEach(read);
    // Версии до «Идеи» сбрасывают оценку, не зная об этом поле.
    if (titleRating(title) != null) read('idea', title[_ratingIdeaField]);
    return out;
  }

  static bool _hasRatingCriteriaFields(Fields title) =>
      title.containsKey('RatingCriteria') ||
      title.containsKey(_ratingIdeaField);

  static void _writeRatingCriteria(Fields title, Map<String, double> criteria) {
    final shared = Map<String, double>.of(criteria);
    final idea = shared.remove('idea');
    if (shared.isEmpty) {
      title.remove('RatingCriteria');
    } else {
      title['RatingCriteria'] = shared;
    }
    if (idea == null) {
      title.remove(_ratingIdeaField);
    } else {
      title[_ratingIdeaField] = idea;
    }
  }

  void setTitleRating(String titleId, double? rating) {
    final current = title(titleId);
    if (current == null) return;
    final next = (rating == null || rating.isNaN || !rating.isFinite)
        ? null
        : (rating.clamp(0.0, 10.0) * 10).round() / 10.0;
    final existing = titleRating(current);
    final hasRatingKey = current.containsKey('Rating');
    final hasCriteriaKey = _hasRatingCriteriaFields(current);
    if (existing == next &&
        hasRatingKey == (next != null) &&
        (next != null || !hasCriteriaKey)) {
      return;
    }
    final updated = Map<String, dynamic>.of(current);
    if (next == null) {
      updated.remove('Rating');
      _writeRatingCriteria(updated, const {});
    } else {
      updated['Rating'] = next;
    }
    _records['title/$titleId'] = pack(updated);
    _changed();
  }

  void setTitleRatingCriteria(String titleId, Map<String, double> criteria) {
    final current = title(titleId);
    if (current == null) return;
    final normalized = <String, double>{};
    for (final c in kRatingCriteria) {
      final v = criteria[c.key];
      if (v == null || v.isNaN || !v.isFinite) continue;
      normalized[c.key] = (v.clamp(0.0, 10.0) * 10).round() / 10.0;
    }
    final existingCriteria = titleRatingCriteria(current);
    final nextRating = normalized.isEmpty
        ? titleRating(current)
        : averageRatingCriteria(normalized);
    final sameCriteria =
        existingCriteria.length == normalized.length &&
        existingCriteria.entries.every((e) => normalized[e.key] == e.value) &&
        _hasRatingCriteriaFields(current) == normalized.isNotEmpty;
    if (sameCriteria && titleRating(current) == nextRating) return;

    final updated = Map<String, dynamic>.of(current);
    _writeRatingCriteria(updated, normalized);
    if (normalized.isNotEmpty) updated['Rating'] = nextRating;
    _records['title/$titleId'] = pack(updated);
    _changed();
  }

  void setTitleRatingCriterion(String titleId, String key, double? value) {
    if (!_ratingCriterionKeys.contains(key)) return;
    final current = title(titleId);
    if (current == null) return;
    final next = Map<String, double>.of(titleRatingCriteria(current));
    if (value == null || value.isNaN || !value.isFinite) {
      next.remove(key);
    } else {
      next[key] = (value.clamp(0.0, 10.0) * 10).round() / 10.0;
    }
    setTitleRatingCriteria(titleId, next);
  }

  void saveTitleRating(
    String titleId, {
    required double? rating,
    required Map<String, double> criteria,
  }) {
    final current = title(titleId);
    if (current == null) return;
    final nextRating = (rating == null || rating.isNaN || !rating.isFinite)
        ? null
        : (rating.clamp(0.0, 10.0) * 10).round() / 10.0;
    final normalizedCriteria = <String, double>{};
    if (nextRating != null) {
      for (final c in kRatingCriteria) {
        final v = criteria[c.key];
        if (v == null || v.isNaN || !v.isFinite) continue;
        normalizedCriteria[c.key] = (v.clamp(0.0, 10.0) * 10).round() / 10.0;
      }
    }
    final existingRating = titleRating(current);
    final existingCriteria = titleRatingCriteria(current);
    final sameCriteria =
        existingCriteria.length == normalizedCriteria.length &&
        existingCriteria.entries.every(
          (e) => normalizedCriteria[e.key] == e.value,
        ) &&
        _hasRatingCriteriaFields(current) == normalizedCriteria.isNotEmpty;
    if (existingRating == nextRating &&
        (current.containsKey('Rating') == (nextRating != null)) &&
        sameCriteria) {
      return;
    }
    final updated = Map<String, dynamic>.of(current);
    if (nextRating == null) {
      updated.remove('Rating');
      _writeRatingCriteria(updated, const {});
    } else {
      updated['Rating'] = nextRating;
      _writeRatingCriteria(updated, normalizedCriteria);
    }
    _records['title/$titleId'] = pack(updated);
    _changed();
  }

  bool _migrateRatingCriteriaFromNotes() {
    var mutated = false;
    for (final key
        in _records.keys.where((k) => k.startsWith('title/')).toList()) {
      final item = fields(_records[key]!);
      if (titleRatingCriteria(item).isNotEmpty) continue;
      final parsed = parseRatingCriteriaFromNotes(item['Notes'] as String?);
      if (parsed.isEmpty) continue;
      final updated = <String, dynamic>{
        ...item,
        'RatingCriteria': parsed,
        if (titleRating(item) == null) 'Rating': averageRatingCriteria(parsed),
      };
      _records[key] = pack(updated);
      mutated = true;
    }
    return mutated;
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
    final current = title(id);
    if (current == null) return;
    _records['status/$id'] = state;
    if (state == 'done') {
      final wd = (current['WatchedDate'] as String?)?.trim() ?? '';
      if (wd.isEmpty) {
        _records['title/$id'] = pack({
          ...current,
          'WatchedDate': formatDateDMY(DateTime.now()),
        });
      }
    }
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
    final nextStatus =
        value &&
            next(title) == null &&
            !waitsForRelease(title) &&
            releasedCount(title) > 0
        ? 'done'
        : 'watching';
    _records['status/$titleId'] = nextStatus;
    if (nextStatus == 'done') {
      final current = this.title(titleId);
      final wd = (current?['WatchedDate'] as String?)?.trim() ?? '';
      if (current != null && wd.isEmpty) {
        _records['title/$titleId'] = pack({
          ...current,
          'WatchedDate': formatDateDMY(DateTime.now()),
        });
      }
    }
    _changed();
  }

  void _writeRetroactiveEvent({
    required Fields title,
    required DateTime at,
    int episodesCount = 0,
    int totalMinutes = 0,
  }) {
    final titleId = title['Id'] as String?;
    if (titleId == null || (episodesCount <= 0 && totalMinutes <= 0)) return;
    final key = 'retro_$titleId';
    final desc = [
      if (episodesCount > 0) '$episodesCount сер.',
      if (totalMinutes > 0) '$totalMinutes мин',
    ].join(' · ');
    _records['event/$key'] = pack({
      'Id': key,
      'TitleId': titleId,
      'TitleName': title['Name'],
      'At': ticks(DateTime(at.year, at.month, at.day, 12)),
      'Action': 'time',
      'EpisodeKey': null,
      'Description': desc,
      'Minutes': totalMinutes,
      if (episodesCount > 0) 'Episodes': episodesCount,
    });
  }

  void populateRetroactiveEpisodes({
    required Fields title,
    required int episodesCount,
    int totalMinutes = 0,
    bool notify = false,
  }) {
    final titleId = title['Id'] as String?;
    if (titleId == null || episodesCount <= 0) return;
    final current = this.title(titleId) ?? title;
    if (episodes(current).isNotEmpty) return;
    final perEp = totalMinutes > 0
        ? (totalMinutes / episodesCount).round().clamp(1, 1000)
        : 24;
    final generatedEps = <Fields>[
      for (var n = 1; n <= episodesCount; n++)
        <String, dynamic>{
          'Key': 'auto:1:$n',
          'Season': 1,
          'Number': n,
          'Name': 'Серия $n',
          'Minutes': perEp,
        },
    ];
    _records['title/$titleId'] = pack({
      ...current,
      'Episodes': generatedEps,
    });
    for (final ep in generatedEps) {
      _records["mark/$titleId/${ep['Key']}"] = '1';
    }
    if (notify) _changed();
  }

  void recordRetroactiveWatch({
    required Fields title,
    required DateTime at,
    int episodesCount = 0,
    int totalMinutes = 0,
    bool populateEpisodes = false,
  }) {
    if (episodesCount <= 0 && totalMinutes <= 0) return;
    if (populateEpisodes && episodesCount > 0) {
      populateRetroactiveEpisodes(
        title: title,
        episodesCount: episodesCount,
        totalMinutes: totalMinutes,
      );
    }
    final tid = title['Id'] as String?;
    _writeRetroactiveEvent(
      title: (tid != null ? this.title(tid) : null) ?? title,
      at: at,
      episodesCount: episodesCount,
      totalMinutes: totalMinutes,
    );
    _changed();
  }

  static String _normalizeSearchKey(String raw) => raw
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'[^\p{L}\d]+', unicode: true), '');

  static String _cleanTitleForSearch(String raw) => raw
      .replaceAll(RegExp(r'\([^)]*\)'), ' ')
      .split(RegExp(r'\s*[|/]\s*'))
      .first
      .replaceAll(RegExp(r'[^\p{L}\d\s:\-]+', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Set<String> _titleCandidateKeys(String rawName) {
    final keys = <String>{};
    void addKey(String value) {
      final norm = _normalizeSearchKey(value);
      if (norm.isNotEmpty) keys.add(norm);
    }

    addKey(rawName);
    addKey(_cleanTitleForSearch(rawName));
    for (final part in rawName.split(RegExp(r'\s*[|/]\s*'))) {
      addKey(part);
      addKey(_cleanTitleForSearch(part));
    }
    return keys;
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    var curr = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      final ca = a.codeUnitAt(i - 1);
      for (var j = 1; j <= b.length; j++) {
        final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }

  static bool _namesMatch(
    Set<String> candidates,
    Iterable<String?> remoteNames,
  ) {
    for (final remote in remoteNames) {
      if (remote == null || remote.trim().isEmpty) continue;
      final remoteKeys = <String>{
        _normalizeSearchKey(remote),
        _normalizeSearchKey(_cleanTitleForSearch(remote)),
      }..remove('');
      for (final rk in remoteKeys) {
        if (candidates.contains(rk)) return true;
        for (final ck in candidates) {
          final minLen = ck.length < rk.length ? ck.length : rk.length;
          final maxLen = ck.length > rk.length ? ck.length : rk.length;
          if (minLen < 5) continue;
          final maxDist = minLen >= 14 ? 2 : 1;
          if ((maxLen - minLen) <= maxDist && _levenshtein(ck, rk) <= maxDist) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static int _parseJikanDuration(String? raw) {
    if (raw == null || raw.isEmpty) return 24;
    var total = 0;
    final hr = RegExp(r'(\d+)\s*hr').firstMatch(raw);
    if (hr != null) total += int.parse(hr.group(1)!) * 60;
    final min = RegExp(r'(\d+)\s*min').firstMatch(raw);
    if (min != null) total += int.parse(min.group(1)!);
    return total > 0 ? total : 24;
  }

  Future<CatalogAutofillResult?> _lookupShikimori(
    Set<String> candidates,
    String searchTerm,
    String yearStr, {
    bool strictMatch = true,
  }) async {
    const query =
        r'query($value:String!){animes(search:$value,limit:8){id name russian synonyms kind episodes episodesAired duration url airedOn{year} poster{mainUrl originalUrl}}}';
    final request = await _client
        .postUrl(Uri.parse('https://shikimori.io/api/graphql'))
        .timeout(const Duration(seconds: 8));
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.userAgentHeader, 'LettList/1.1.5');
    request.add(
      utf8.encode(
        jsonEncode({
          'query': query,
          'variables': {'value': searchTerm},
        }),
      ),
    );
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode == 429) {
      await response.drain<void>().catchError((_) {});
      throw const HttpException('HTTP 429');
    }
    final body = await readBody(response, timeout: const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final parsed = jsonDecode(body);
    final animes =
        ((parsed is Map ? parsed['data'] : null) as Map?)?['animes'] as List?;
    if (animes == null || animes.isEmpty) return null;

    Map<String, dynamic>? best;
    Map<String, dynamic>? fallbackFirst;
    for (final rawAnime in animes) {
      if (rawAnime is! Map) continue;
      final anime = rawAnime.cast<String, dynamic>();
      fallbackFirst ??= anime;
      final synonyms = (anime['synonyms'] as List?)?.whereType<String>() ?? const [];
      if (!_namesMatch(candidates, [
        anime['name'] as String?,
        anime['russian'] as String?,
        ...synonyms,
      ])) {
        continue;
      }
      final airedYear =
          ((anime['airedOn'] as Map?)?['year'] as num?)?.toInt().toString() ??
          '';
      if (yearStr.isNotEmpty && airedYear == yearStr) {
        best = anime;
        break;
      }
      best ??= anime;
    }
    best ??= strictMatch ? null : fallbackFirst;
    if (best == null) return null;

    final eps =
        (best['episodes'] as num?)?.toInt() ??
        (best['episodesAired'] as num?)?.toInt() ??
        0;
    final aired = (best['episodesAired'] as num?)?.toInt() ?? 0;
    final finalEps = eps > 0 ? eps : aired;
    if (strictMatch && finalEps <= 0) return null;

    final rawDuration = (best['duration'] as num?)?.toInt() ?? 0;
    final duration = rawDuration > 0 ? rawDuration : 24;
    final ru = (best['russian'] as String?)?.trim() ?? '';
    final orig = (best['name'] as String?)?.trim() ?? '';
    final posterMap = best['poster'] as Map?;
    final posterUrl =
        (posterMap?['mainUrl'] as String?) ??
        (posterMap?['originalUrl'] as String?);
    final year = ((best['airedOn'] as Map?)?['year'] as num?)?.toInt().toString();
    return (
      name: ru.isNotEmpty ? ru : (orig.isNotEmpty ? orig : searchTerm),
      year: year,
      poster: posterUrl,
      catalogUrl: best['url'] as String?,
      catalogId: int.tryParse(best['id']?.toString() ?? ''),
      episodes: finalEps,
      durationMinutes: duration,
      source: 'Shikimori',
    );
  }

  Future<CatalogAutofillResult?> _lookupJikan(
    Set<String> candidates,
    String searchTerm,
    String yearStr, {
    bool strictMatch = true,
  }) async {
    final uri = Uri.https('api.jikan.moe', '/v4/anime', {
      'q': searchTerm,
      'limit': '6',
    });
    final request = await _client.getUrl(uri).timeout(const Duration(seconds: 8));
    request.headers.set(HttpHeaders.userAgentHeader, 'LettList/1.1.5');
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode == 429) {
      await response.drain<void>().catchError((_) {});
      throw const HttpException('HTTP 429');
    }
    final body = await readBody(response, timeout: const Duration(seconds: 8));
    if (response.statusCode != 200) {
      return null;
    }
    final parsed = jsonDecode(body);
    final items = (parsed is Map ? parsed['data'] : null) as List?;
    if (items == null || items.isEmpty) return null;

    Map<String, dynamic>? best;
    Map<String, dynamic>? fallbackFirst;
    for (final rawAnime in items) {
      if (rawAnime is! Map) continue;
      final anime = rawAnime.cast<String, dynamic>();
      fallbackFirst ??= anime;
      final remoteNames = <String?>[
        anime['title'] as String?,
        anime['title_english'] as String?,
        anime['title_japanese'] as String?,
        ...?((anime['title_synonyms'] as List?)?.whereType<String>()),
        if (anime['titles'] is List)
          for (final t in anime['titles'] as List)
            if (t is Map) t['title'] as String?,
      ];
      if (!_namesMatch(candidates, remoteNames)) continue;
      final airedYear =
          ((((anime['aired'] as Map?)?['prop'] as Map?)?['from'] as Map?)?['year']
                  as num?)
              ?.toInt()
              .toString() ??
          (anime['year'] as num?)?.toInt().toString() ??
          '';
      if (yearStr.isNotEmpty && airedYear == yearStr) {
        best = anime;
        break;
      }
      best ??= anime;
    }
    best ??= strictMatch ? null : fallbackFirst;
    if (best == null) return null;
    final eps = (best['episodes'] as num?)?.toInt() ?? 0;
    if (strictMatch && eps <= 0) return null;

    final titleName =
        (best['title'] as String?)?.trim() ??
        (best['title_english'] as String?)?.trim() ??
        searchTerm;
    final airedYear =
        ((((best['aired'] as Map?)?['prop'] as Map?)?['from'] as Map?)?['year']
                as num?)
            ?.toInt()
            .toString() ??
        (best['year'] as num?)?.toInt().toString();
    final posterUrl =
        ((best['images'] as Map?)?['jpg'] as Map?)?['image_url'] as String?;
    return (
      name: titleName.isNotEmpty ? titleName : searchTerm,
      year: airedYear,
      poster: posterUrl,
      catalogUrl: best['url'] as String?,
      catalogId: (best['mal_id'] as num?)?.toInt(),
      episodes: eps,
      durationMinutes: _parseJikanDuration(best['duration'] as String?),
      source: 'Jikan',
    );
  }

  Future<CatalogAutofillResult?> _lookupTvmaze(
    Set<String> candidates,
    String searchTerm,
    String yearStr, {
    bool strictMatch = true,
  }) async {
    final uri = Uri.https('api.tvmaze.com', '/search/shows', {'q': searchTerm});
    final request = await _client.getUrl(uri).timeout(const Duration(seconds: 8));
    request.headers.set(HttpHeaders.userAgentHeader, 'LettList/1.1.5');
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode == 429) {
      await response.drain<void>().catchError((_) {});
      throw const HttpException('HTTP 429');
    }
    final body = await readBody(response, timeout: const Duration(seconds: 8));
    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(body);
    if (decoded is! List || decoded.isEmpty) return null;

    Map<String, dynamic>? bestShow;
    Map<String, dynamic>? fallbackFirst;
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final show = entry['show'];
      if (show is! Map) continue;
      final typed = show.cast<String, dynamic>();
      fallbackFirst ??= typed;
      if (!_namesMatch(candidates, [typed['name'] as String?])) continue;
      final premiered = (typed['premiered'] as String?) ?? '';
      if (yearStr.isNotEmpty && premiered.startsWith(yearStr)) {
        bestShow = typed;
        break;
      }
      bestShow ??= typed;
    }
    bestShow ??= strictMatch ? null : fallbackFirst;
    if (bestShow == null) return null;
    final showId = (bestShow['id'] as num?)?.toInt();
    if (showId == null) return null;

    final epReq = await _client
        .getUrl(Uri.https('api.tvmaze.com', '/shows/$showId/episodes'))
        .timeout(const Duration(seconds: 8));
    epReq.headers.set(HttpHeaders.userAgentHeader, 'LettList/1.1.5');
    final epRes = await epReq.close().timeout(const Duration(seconds: 8));
    final epBody = await readBody(epRes, timeout: const Duration(seconds: 8));
    if (epRes.statusCode != 200) return null;
    final epList = jsonDecode(epBody);
    if (epList is! List || epList.isEmpty) return null;

    final avgRuntime = (bestShow['averageRuntime'] as num?)?.toInt() ?? 24;
    var count = 0;
    var totalMinutes = 0;
    for (final rawEp in epList) {
      if (rawEp is! Map) continue;
      final season = (rawEp['season'] as num?)?.toInt() ?? 0;
      final number = (rawEp['number'] as num?)?.toInt() ?? 0;
      if (season <= 0 || number <= 0) continue;
      count++;
      final runtime = (rawEp['runtime'] as num?)?.toInt() ?? avgRuntime;
      totalMinutes += runtime > 0 ? runtime : 24;
    }
    if (strictMatch && count <= 0) return null;
    final avgPerEp = count > 0 ? (totalMinutes / count).round() : avgRuntime;
    final premiered = (bestShow['premiered'] as String?) ?? '';
    final year = premiered.length >= 4 ? premiered.substring(0, 4) : null;
    final imageMap = bestShow['image'] as Map?;
    final posterUrl =
        (imageMap?['medium'] as String?) ?? (imageMap?['original'] as String?);
    return (
      name: (bestShow['name'] as String?)?.trim() ?? searchTerm,
      year: year,
      poster: posterUrl,
      catalogUrl: bestShow['url'] as String?,
      catalogId: showId,
      episodes: count,
      durationMinutes: avgPerEp > 0 ? avgPerEp : 24,
      source: 'TVmaze',
    );
  }

  Future<CatalogAutofillResult?> lookupCatalogMetadata(
    String rawName, {
    String kind = 'Аниме',
  }) async {
    if (lookupMetadataOverride != null) {
      return lookupMetadataOverride!(rawName, kind);
    }
    final searchTerm = _cleanTitleForSearch(rawName);
    if (searchTerm.length < 2) return null;
    final candidates = _titleCandidateKeys(rawName);

    if (kind == 'Аниме' || kind == 'Анимация') {
      final shiki = await _lookupShikimori(
        candidates,
        searchTerm,
        '',
        strictMatch: false,
      );
      if (shiki != null) return shiki;

      final jikan = await _lookupJikan(
        candidates,
        searchTerm,
        '',
        strictMatch: false,
      );
      if (jikan != null) return jikan;
    }

    if (kind != 'Манга' &&
        kind != 'Ранобэ' &&
        kind != 'Книга' &&
        kind != 'Игра') {
      return _lookupTvmaze(
        candidates,
        searchTerm,
        '',
        strictMatch: false,
      );
    }
    return null;
  }

  Future<({int episodes, int duration})?> _lookupCatalogDuration(
    Fields title,
  ) async {
    final kind = title['Kind'] as String? ?? '';
    if (kind == 'Манга' || kind == 'Книга' || kind == 'Игра') return null;
    final rawName = (title['Name'] as String? ?? '').trim();
    if (rawName.isEmpty) return null;
    final candidates = _titleCandidateKeys(rawName);
    if (candidates.isEmpty) return null;
    final searchTerm = _cleanTitleForSearch(rawName);
    if (searchTerm.length < 2) return null;
    final yearStr = (title['Year'] as String?)?.trim() ?? '';

    if (kind == 'Аниме' || kind == 'Анимация') {
      final shiki = await _lookupShikimori(candidates, searchTerm, yearStr);
      if (shiki != null) {
        return (episodes: shiki.episodes, duration: shiki.durationMinutes);
      }

      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (_disposed) return null;
      final jikan = await _lookupJikan(candidates, searchTerm, yearStr);
      if (jikan != null) {
        return (episodes: jikan.episodes, duration: jikan.durationMinutes);
      }
    }

    if (kind != 'Аниме') {
      final tvmaze = await _lookupTvmaze(candidates, searchTerm, yearStr);
      if (tvmaze != null) {
        return (episodes: tvmaze.episodes, duration: tvmaze.durationMinutes);
      }
    }
    return null;
  }

  Future<({int updated, int remaining})> estimateWatchedTimes({
    int maxCatalogLookups = 50,
    Future<({int episodes, int duration})?> Function(Fields title)?
    lookupOverride,
  }) async {
    if (_disposed) return (updated: 0, remaining: 0);
    final titlesWithWatchEvents = <String>{};
    for (final event in history) {
      final tid = event['TitleId'] as String?;
      final action = event['Action'] as String?;
      if (tid != null && (action == 'watched' || action == 'time')) {
        titlesWithWatchEvents.add(tid);
      }
    }

    final candidates = <({Fields title, DateTime watchedAt})>[];
    for (final item in titles) {
      if (category(item) != 'Тайтлы') continue;
      final tid = item['Id'] as String?;
      if (tid == null || status(tid) != 'done') continue;
      if (titlesWithWatchEvents.contains(tid)) continue;
      final watchedAt = parseWatchedDate(item['WatchedDate'] as String?);
      if (watchedAt == null) continue;
      candidates.add((title: item, watchedAt: watchedAt));
    }
    if (candidates.isEmpty) return (updated: 0, remaining: 0);

    candidates.sort((a, b) => b.watchedAt.compareTo(a.watchedAt));

    var estimated = 0;
    var remaining = 0;
    var lookups = 0;
    var aborted = false;
    var dirty = false;

    for (final entry in candidates) {
      if (_disposed) break;
      final item = entry.title;
      final tid = item['Id'] as String;
      final eps = episodes(item);
      var epMinutes = 0;
      for (final ep in eps) {
        epMinutes += (ep['Minutes'] as num?)?.toInt() ?? 0;
      }
      if (eps.isNotEmpty && epMinutes > 0) {
        _writeRetroactiveEvent(
          title: item,
          at: entry.watchedAt,
          episodesCount: eps.length,
          totalMinutes: epMinutes,
        );
        estimated++;
        dirty = true;
        continue;
      }

      if ((item['WatchTimeLookupVer'] as num?)?.toInt() == 2) {
        continue;
      }
      if (aborted || lookups >= maxCatalogLookups) {
        remaining++;
        continue;
      }
      lookups++;
      try {
        final found = lookupOverride != null
            ? await lookupOverride(item)
            : await _lookupCatalogDuration(item);
        if (_disposed) break;
        if (found != null && found.episodes > 0) {
          final dur = found.duration > 0 ? found.duration : 24;
          final current = title(tid) ?? item;
          if (episodes(current).isEmpty) {
            final generatedEps = <Fields>[
              for (var n = 1; n <= found.episodes; n++)
                <String, dynamic>{
                  'Key': 'auto:1:$n',
                  'Season': 1,
                  'Number': n,
                  'Name': 'Серия $n',
                  'Minutes': dur,
                },
            ];
            _records['title/$tid'] = pack({
              ...current,
              'Episodes': generatedEps,
              'WatchTimeLookupVer': 2,
            });
            for (final ep in generatedEps) {
              _records["mark/$tid/${ep['Key']}"] = '1';
            }
          }
          _writeRetroactiveEvent(
            title: title(tid) ?? current,
            at: entry.watchedAt,
            episodesCount: found.episodes,
            totalMinutes: found.episodes * dur,
          );
          estimated++;
          dirty = true;
        } else {
          _records['title/$tid'] = pack({
            ...item,
            'WatchTimeLookupVer': 2,
          });
          dirty = true;
        }
        if (lookupOverride == null && lookups < maxCatalogLookups) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      } catch (_) {
        aborted = true;
        remaining++;
      }
    }

    if (dirty && !_disposed) {
      _changed();
    }
    return (updated: estimated, remaining: remaining);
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

  static List<Fields> _cloneSubtasks(Object? raw) {
    if (raw is! List) return <Fields>[];
    final out = <Fields>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final subId = entry['Id'];
      final name = entry['Name'];
      if (subId is! String || subId.isEmpty || name is! String) continue;
      out.add(<String, dynamic>{
        'Id': subId,
        'Name': name,
        'Done': entry['Done'] == true,
        'Children': _cloneSubtasks(entry['Children']),
      });
    }
    return out;
  }

  List<Fields> subtasksOf(Fields task) => _cloneSubtasks(task['Subtasks']);

  ({int done, int total}) subtaskCounts(Fields task) {
    var done = 0;
    var total = 0;
    void walk(List<Fields> nodes) {
      for (final node in nodes) {
        total++;
        if (node['Done'] == true) done++;
        walk(_cloneSubtasks(node['Children']));
      }
    }

    walk(subtasksOf(task));
    return (done: done, total: total);
  }

  void addSubtask(
    String taskId, {
    String? parentSubtaskId,
    required String name,
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final item = task(taskId);
    if (item == null) return;
    final tree = subtasksOf(item);
    final node = <String, dynamic>{
      'Id': id(),
      'Name': trimmed,
      'Done': false,
      'Children': <Fields>[],
    };
    if (parentSubtaskId == null) {
      tree.add(node);
    } else {
      bool insertInto(List<Fields> nodes) {
        for (final entry in nodes) {
          if (entry['Id'] == parentSubtaskId) {
            final children = entry['Children'] as List<Fields>;
            children.add(node);
            return true;
          }
          if (insertInto(entry['Children'] as List<Fields>)) return true;
        }
        return false;
      }

      if (!insertInto(tree)) return;
    }
    item['Subtasks'] = tree;
    putTask(item);
  }

  void toggleSubtask(String taskId, String subtaskId, bool done) {
    final item = task(taskId);
    if (item == null) return;
    final tree = subtasksOf(item);
    bool flip(List<Fields> nodes) {
      for (final entry in nodes) {
        if (entry['Id'] == subtaskId) {
          entry['Done'] = done;
          return true;
        }
        if (flip(entry['Children'] as List<Fields>)) return true;
      }
      return false;
    }

    if (!flip(tree)) return;
    item['Subtasks'] = tree;
    putTask(item);
  }

  void renameSubtask(String taskId, String subtaskId, String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final item = task(taskId);
    if (item == null) return;
    final tree = subtasksOf(item);
    bool rename(List<Fields> nodes) {
      for (final entry in nodes) {
        if (entry['Id'] == subtaskId) {
          entry['Name'] = trimmed;
          return true;
        }
        if (rename(entry['Children'] as List<Fields>)) return true;
      }
      return false;
    }

    if (!rename(tree)) return;
    item['Subtasks'] = tree;
    putTask(item);
  }

  void removeSubtask(String taskId, String subtaskId) {
    final item = task(taskId);
    if (item == null) return;
    final tree = subtasksOf(item);
    bool removeFrom(List<Fields> nodes) {
      for (var i = 0; i < nodes.length; i++) {
        if (nodes[i]['Id'] == subtaskId) {
          nodes.removeAt(i);
          return true;
        }
        if (removeFrom(nodes[i]['Children'] as List<Fields>)) return true;
      }
      return false;
    }

    if (!removeFrom(tree)) return;
    if (tree.isEmpty) {
      item.remove('Subtasks');
    } else {
      item['Subtasks'] = tree;
    }
    putTask(item);
  }

  void setTaskDone(String id, bool done) {
    final item = task(id);
    if (item == null || (item['Done'] == true) == done) return;
    item['Done'] = done;
    if (done) {
      item['CompletedAt'] = ticks(DateTime.now());
    } else {
      item.remove('CompletedAt');
    }
    putTask(item);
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
            'title': tr('Напоминание LettList'),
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
                'name': trSequelNotificationName(
                  '${item['Name'] ?? ''}',
                  '$dd.$mm.$yyyy',
                ),
                'title': tr('Продолжение LettList'),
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
    _invalidateDecodedCache();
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

  final Set<void Function()> _drafts = {};

  /// Поле с ещё не сохранённым текстом: [commit] вызывается, когда приложение
  /// уходит в фон или закрывается.
  void addDraft(void Function() commit) => _drafts.add(commit);
  void removeDraft(void Function() commit) => _drafts.remove(commit);

  void _commitDrafts() {
    for (final commit in _drafts.toList()) {
      commit();
    }
  }

  Future<void> flush() {
    _commitDrafts();
    return _writes;
  }

  Future<void> _save() {
    if (!persist) {
      _profileIdPending = false;
      storageError = null;
      return _writes;
    }
    final snapshot = <String, Object?>{
      'records': Map.of(_records),
      'baseline': Map.of(_baseline),
      'address': address,
      'remoteAddress': remoteAddress,
      'key': _key,
      'hubVersion': _hubVersion,
      'hubAvatarRev': _hubAvatarRev,
      'hubOwner': _hubOwner,
      'pendingHubName': _pendingHubName,
      'themeId': themeId,
      'railCentered': railCentered,
      'vibration': vibration,
      'language': language,
      if (_titleOrder.isNotEmpty) 'titleOrder': Map.of(_titleOrder),
      if (_collectionOrder.isNotEmpty) 'collectionOrder': Map.of(_collectionOrder),
      'profile': {
        'name': profileName,
        'handle': profileHandle,
        'deviceId': _profileDeviceId,
        'deviceName': _profileDeviceName,
      },
    };
    // Пока предыдущая запись идёт, несколько правок подряд копятся в одной
    // следующей: на диск попадает самый свежий снимок.
    final waiting = _pendingSave;
    if (waiting != null && waiting.file.path == file.path) {
      waiting.snapshot = snapshot;
      return _writes;
    }
    final pending = _PendingSave(file, snapshot);
    _pendingSave = pending;
    _writes = _writes.then((_) async {
      if (identical(_pendingSave, pending)) _pendingSave = null;
      final path = pending.file.path;
      try {
        try {
          await _writeInBackground(path, pending.snapshot);
        } on FileSystemException {
          rethrow;
        } catch (_) {
          // Изолят не запустился — данные важнее плавности.
          _writeSnapshot(path, pending.snapshot);
        }
        _profileIdPending = false;
        if (storageError != null) {
          storageError = null;
          _notify();
        }
      } on FileSystemException {
        storageError = tr('Телефон не смог сохранить список.');
        _notify();
      }
    });
    return _writes;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _notifySyncStatus() {
    if (!_disposed) _syncStatus.value++;
  }

  Object get _visibleSyncState => (
    syncError,
    online,
    activeTransport,
    hubConnected,
    profileName,
    profileHandle,
  );

  /// Синхронизация без новостей не должна перерисовывать всё окно.
  void _notifyAfterSync(Object before) {
    if (_visibleSyncState != before) {
      _notify();
    }
    _notifySyncStatus();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _firstSync?.cancel();
    _firstAlerts?.cancel();
    _push?.cancel();
    _hub.close();
    _client.close(force: true);
    _syncStatus.dispose();
    super.dispose();
  }
}

String category(Fields title) => switch (title['Kind']) {
  'Манга' || 'Ранобэ' => 'Чтение',
  'Поиск' || 'Ссылка' => 'Ссылки',
  _ => 'Тайтлы',
};

String episodeLabel(Fields episode) {
  final number = episode['Number'] as int;
  final season = episode['Season'] as int;
  final partName = (episode['PartName'] as String?)?.trim();
  return trEpisodeShort(season, number, partName);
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

const List<({String key, String label})> kRatingCriteria = [
  (key: 'plot', label: 'Сюжет'),
  (key: 'characters', label: 'Персонажи'),
  (key: 'visual', label: 'Визуал'),
  (key: 'sound', label: 'Звук'),
  (key: 'pacing', label: 'Темп'),
  (key: 'idea', label: 'Идея'),
];

/// «Идея» лежит отдельно от RatingCriteria: версии с пятью критериями
/// перезаписывают RatingCriteria целиком, а незнакомые поля тайтла сохраняют.
const _ratingIdeaField = 'RatingIdea';

const Set<String> _ratingCriterionKeys = {
  'plot',
  'characters',
  'visual',
  'sound',
  'pacing',
  'idea',
};

Map<String, double> parseRatingCriteriaFromNotes(String? notes) {
  if (notes == null || notes.trim().isEmpty) return const {};
  double? detectedScale;
  final rawScores = <String, double>{};
  final scaleRe = RegExp(r'^[хx]\s*/\s*(\d+)', caseSensitive: false);
  final critRe = RegExp(
    r'^([а-яё]+)\s*:\s*([0-9]+(?:[.,][0-9]+)?)',
    caseSensitive: false,
  );
  final reviewRe = RegExp(r'^отзыв\s*:', caseSensitive: false);

  for (final rawLine in notes.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (reviewRe.hasMatch(line)) break;
    final sm = scaleRe.firstMatch(line);
    if (sm != null) {
      final parsedScale = double.tryParse(sm.group(1)!);
      if (parsedScale != null && parsedScale > 0) {
        detectedScale = parsedScale;
      }
      continue;
    }
    final cm = critRe.firstMatch(line);
    if (cm == null) continue;
    final name = cm.group(1)!.toLowerCase().replaceAll('ё', 'е');
    final key = switch (name) {
      'сюжет' => 'plot',
      'персонажи' => 'characters',
      'визуал' || 'рисовка' => 'visual',
      'звук' || 'музыка' || 'озвучка' => 'sound',
      'темп' || 'интерес' || 'вовлеченность' => 'pacing',
      _ => null,
    };
    if (key == null) continue;
    final val = double.tryParse(cm.group(2)!.replaceAll(',', '.'));
    if (val == null || val.isNaN || !val.isFinite || val < 0) continue;
    rawScores[key] = val;
  }

  if (rawScores.length < 2) return const {};
  var maxVal = 0.0;
  for (final v in rawScores.values) {
    if (v > maxVal) maxVal = v;
  }
  final scale = (detectedScale != null && detectedScale > 0)
      ? detectedScale
      : (maxVal <= 10.0 ? 10.0 : 100.0);

  final result = <String, double>{};
  for (final c in kRatingCriteria) {
    final raw = rawScores[c.key];
    if (raw == null) continue;
    final normalized =
        (((raw / scale) * 10.0).clamp(0.0, 10.0) * 10).round() / 10.0;
    result[c.key] = normalized;
  }
  return result.length >= 2 ? result : const {};
}

String formatRating(double value) {
  final rounded = (value.clamp(0.0, 10.0) * 10).round() / 10.0;
  final text = rounded.toStringAsFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

String formatDateDMY(DateTime d) {
  final dd = d.day.toString().padLeft(2, '0');
  final mm = d.month.toString().padLeft(2, '0');
  return '$dd.$mm.${d.year}';
}

const Map<String, int> _ruMonthNumbers = {
  'января': 1,
  'январь': 1,
  'февраля': 2,
  'февраль': 2,
  'марта': 3,
  'март': 3,
  'апреля': 4,
  'апрель': 4,
  'мая': 5,
  'май': 5,
  'июня': 6,
  'июнь': 6,
  'июля': 7,
  'июль': 7,
  'августа': 8,
  'август': 8,
  'сентября': 9,
  'сентябрь': 9,
  'октября': 10,
  'октябрь': 10,
  'ноября': 11,
  'ноябрь': 11,
  'декабря': 12,
  'декабрь': 12,
};

DateTime? parseWatchedDate(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('до ') ||
      lower.startsWith('примерно') ||
      lower.startsWith('около')) {
    return null;
  }

  DateTime? validate(int y, int m, int d) {
    final fullYear = y < 100 ? 2000 + y : y;
    if (fullYear < 1990 || fullYear > 2100 || m < 1 || m > 12 || d < 1 || d > 31) {
      return null;
    }
    final dt = DateTime(fullYear, m, d);
    if (dt.year != fullYear || dt.month != m || dt.day != d) return null;
    return dt;
  }

  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(trimmed);
  if (iso != null) {
    return validate(
      int.parse(iso.group(1)!),
      int.parse(iso.group(2)!),
      int.parse(iso.group(3)!),
    );
  }

  final dmy = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{2,4})$').firstMatch(trimmed);
  if (dmy != null) {
    return validate(
      int.parse(dmy.group(3)!),
      int.parse(dmy.group(2)!),
      int.parse(dmy.group(1)!),
    );
  }

  final ru = RegExp(
    r'^(\d{1,2})\s+([а-яё]+)\s+(\d{4})(?:\s*г\.?)?$',
    caseSensitive: false,
  ).firstMatch(lower);
  if (ru != null) {
    final month = _ruMonthNumbers[ru.group(2)!];
    if (month == null) return null;
    return validate(
      int.parse(ru.group(3)!),
      month,
      int.parse(ru.group(1)!),
    );
  }

  final ruMonthYear = RegExp(
    r'^([а-яё]+)\s+(\d{4})(?:\s*г\.?)?$',
    caseSensitive: false,
  ).firstMatch(lower);
  if (ruMonthYear != null) {
    final month = _ruMonthNumbers[ruMonthYear.group(1)!];
    if (month != null) {
      return validate(int.parse(ruMonthYear.group(2)!), month, 15);
    }
  }

  final yearOnly = RegExp(
    r'^(?:в\s+)?(\d{4})(?:\s*г\.?)?$',
    caseSensitive: false,
  ).firstMatch(lower);
  if (yearOnly != null) {
    return validate(int.parse(yearOnly.group(1)!), 6, 15);
  }

  return null;
}
