import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:letthub_sdk/letthub_sdk.dart';

import 'letthub_sync.dart';
import 'poster_cache.dart';
import 'haptics.dart';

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

String _mergeReleasedEpisodes(String? baseline, String local, String remote) {
  final localTitle = fields(local);
  final incoming = fields(remote);
  final previous = baseline == null ? null : fields(baseline);

  Map<int, Fields> partsBySeason(Fields? title) => {
    for (final part in (title?['WatchParts'] as List? ?? []).whereType<Map>())
      if (part['Season'] is int)
        part['Season'] as int: part.cast<String, dynamic>(),
  };
  final localParts = partsBySeason(localTitle);
  final remoteParts = partsBySeason(incoming);
  final oldParts = partsBySeason(previous);
  final episodes = (localTitle['Episodes'] as List? ?? []).cast<Fields>();
  final remoteEpisodes = (incoming['Episodes'] as List? ?? []).cast<Fields>();
  var changed = false;
  for (final entry in localParts.entries) {
    final part = entry.value;
    final other = remoteParts[entry.key];
    final released = (part['Released'] as num?)?.toInt() ?? 0;
    final newCount = (other?['Released'] as num?)?.toInt() ?? 0;
    final oldCount = (oldParts[entry.key]?['Released'] as num?)?.toInt() ?? 0;
    final localKey = part['CatalogKey'] as String?;
    final otherKey = other?['CatalogKey'] as String?;
    if (newCount <= max(released, oldCount) ||
        (localKey?.isNotEmpty == true &&
            otherKey?.isNotEmpty == true &&
            localKey != otherKey)) {
      continue;
    }
    part['Released'] = newCount;
    final total = (part['Total'] as num?)?.toInt() ?? 0;
    if (total > 0) part['Total'] = max(total, newCount);
    final fresh = remoteEpisodes.where((episode) {
      final number = (episode['Number'] as num?)?.toInt() ?? 0;
      return episode['Season'] == entry.key &&
          number > released &&
          number <= newCount;
    }).toList();
    final numbers = fresh.map((episode) => episode['Number']).toSet();
    episodes.removeWhere(
      (episode) =>
          episode['Season'] == entry.key && numbers.contains(episode['Number']),
    );
    episodes.addAll(fresh);
    changed = true;
  }
  if (!changed) return local;
  final parts = localParts.keys.toList();
  int rank(Object? season) {
    final index = parts.indexOf(season is int ? season : 0);
    return index < 0 ? parts.length : index;
  }

  episodes.sort((a, b) {
    final byPart = rank(a['Season']).compareTo(rank(b['Season']));
    if (byPart != 0) return byPart;
    final bySeason = (a['Season'] as num).compareTo(b['Season'] as num);
    return bySeason != 0
        ? bySeason
        : (a['Number'] as num).compareTo(b['Number'] as num);
  });
  localTitle['Episodes'] = episodes;
  return pack(localTitle);
}

Records merge(Records baseline, Records local, Records remote) {
  final result = Map<String, String>.of(remote);
  for (final entry in local.entries) {
    if (baseline[entry.key] != entry.value ||
        (_isProfileField(entry.key) && !remote.containsKey(entry.key))) {
      final incoming = remote[entry.key];
      final previous = baseline[entry.key];
      result[entry.key] =
          entry.key.startsWith('title/') &&
              incoming != null &&
              incoming != previous &&
              incoming != entry.value
          ? _mergeReleasedEpisodes(previous, entry.value, incoming)
          : entry.value;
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

  final File file;
  final bool persist;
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
  File get _hubAvatarFile => File('${file.parent.path}/cache/avatar.bin');
  Records _records = {};
  Records _baseline = {};
  String address = '';
  String remoteAddress = '';
  String _key = '';
  String get key => _key;
  String themeId = 'silver';
  int hapticLevel = 2;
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
  String get profileDeviceName =>
      _profileDeviceName.isNotEmpty ? _profileDeviceName : 'Android';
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
      ? 'Не подключено'
      : online
      ? 'Онлайн'
      : syncError != null
      ? 'Нет связи'
      : 'Проверка…';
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
      remoteAddress = stored['remoteAddress'] as String? ?? '';
      _key = stored['key'] as String? ?? '';
      _hubVersion = (stored['hubVersion'] as num?)?.toInt() ?? 0;
      _hubAvatarRev = (stored['hubAvatarRev'] as num?)?.toInt() ?? 0;
      _hubOwner = stored['hubOwner'] as String?;
      _pendingHubName = stored['pendingHubName'] as String?;
      themeId = stored['themeId'] as String? ?? 'silver';
      hapticLevel = ((stored['hapticLevel'] as num?)?.toInt() ?? 2).clamp(0, 3);
      hapticStrength = hapticLevel;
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
    }
    try {
      await _hub.init();
    } on PlatformException {
      syncError = 'Защищённое хранилище LettID недоступно.';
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
    syncError = 'Сессия LettHub истекла. Войдите снова.';
    _notify();
  }

  Future<void> _finishHubAuth(Future<AuthSession> Function() action) async {
    if (_hubAuthInProgress || busy) {
      throw const FormatException('Дождись завершения текущей синхронизации.');
    }
    _hubAuthInProgress = true;
    try {
      final session = await action();
      _config++;
      if (_hubOwner != null && _hubOwner != session.user.id) {
        await _hub.logout();
        throw const FormatException(
          'Эта библиотека уже привязана к другому LettID.',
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
      throw const FormatException('Сначала войди в аккаунт LettID.');
    }
    if (AvatarValidator.detectMime(bytes) == null) {
      throw const FormatException('Нужен файл PNG или JPEG до 256 КиБ.');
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
      throw const FormatException('Сначала войди в аккаунт LettID.');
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
      _notify();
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
    _poll ??= Timer.periodic(const Duration(seconds: 45), (_) {
      if (_active) unawaited(sync());
    });
    scheduleMicrotask(() {
      if (!_disposed) unawaited(sync());
    });
    unawaited(_alerts());
  }

  void active(bool active) {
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
      throw const FormatException(
        'Эта библиотека синхронизируется через LettID.',
      );
    }
    if (next.isEmpty && nextRemote.isEmpty) {
      throw const FormatException('Укажи хотя бы один адрес HTTP(S) моста.');
    }
    if ((next.isNotEmpty &&
            (endpoint(next) == null || !isLocalBridgeAddress(next))) ||
        (nextRemote.isNotEmpty &&
            (endpoint(nextRemote) == null ||
                !isLocalBridgeAddress(nextRemote))) ||
        !RegExp(r'^[!-~]{24,512}$').hasMatch(secret)) {
      throw const FormatException(
        'Укажи адрес моста в локальной сети и ключ без пробелов.',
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
      throw const FormatException('Сначала подключи мост LettList.');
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
          throw const FormatException('Мост отклонил ключ подключения.');
        }
        if (response.statusCode == 404) {
          throw const FormatException(
            'Этот мост не поддерживает подключение по коду.',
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
          throw const FormatException('Сервер не вернул код подключения.');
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
          throw const FormatException(
            'Не удалось связаться с мостом для создания кода.',
          );
        }
      }
    }
    if (lastFormatError != null) throw lastFormatError;
    throw const FormatException(
      'Не удалось связаться с мостом для создания кода.',
    );
  }

  Future<void> connectWithCode(String serverAddress, String code) async {
    var trimmedServer = serverAddress.trim();
    if (trimmedServer.isNotEmpty && !trimmedServer.contains('://')) {
      trimmedServer = 'http://$trimmedServer';
    }
    final uri = endpointFor(trimmedServer, '/v1/pair/redeem');
    if (uri == null) {
      throw const FormatException('Укажи корректный адрес сервера моста.');
    }
    final cleanCode = code.replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^[0-9]{6}$').hasMatch(cleanCode)) {
      throw const FormatException('Введи 6-значный код подключения.');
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
      throw const FormatException(
        'Не удалось связаться с мостом по этому адресу.',
      );
    }
    if (response.statusCode == 400 ||
        response.statusCode == 404 ||
        response.statusCode == 410) {
      throw const FormatException(
        'Код недействителен, уже использован или истёк.',
      );
    }
    if (response.statusCode == 429) {
      throw const FormatException('Слишком много попыток. Попробуй позже.');
    }
    if (response.statusCode != 200) {
      throw FormatException(
        'Мост вернул ошибку (HTTP ${response.statusCode}).',
      );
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
      throw const FormatException('Сервер не вернул ключ моста.');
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
    busy = true;
    syncError = null;
    _notify();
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
              throw const FormatException(
                'Сервер не ответил как мост LettList.',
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
        throw lastNetworkError ?? const SocketException('Мост недоступен.');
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
          throw const FormatException('Сервер не ответил как мост LettList.');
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
        _etag = published ? null : tag;
        activeTransport = winnerLabel;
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

  Future<void> _syncLettHub(int config) async {
    busy = true;
    syncError = null;
    _notify();
    try {
      final profile = await _hub.fetchProfile();
      if (_disposed || config != _config) return;
      if (_hubOwner != null && _hubOwner != profile.id) {
        await _hub.logout();
        throw const FormatException(
          'Эта библиотека привязана к другому LettID.',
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
      _hubVersion = outcome.version;
      activeTransport = 'LettHub';
      lastSync = DateTime.now();
      if (changed || checkpoint || _profileIdPending) await _save();
      if (changed) unawaited(_alerts());
      if (!mapEquals(visible, next)) _schedule();
    } on ApiException catch (e) {
      if (config == _config) {
        syncError = e.code == 'conflict'
            ? 'Мост занят другим устройством. Повторим синхронизацию.'
            : e.localizedMessage;
      }
    } on FormatException catch (error) {
      if (config == _config) syncError = error.message;
    } catch (_) {
      if (config == _config) {
        syncError =
            'Сервер LettHub недоступен. Изменения сохранены на телефоне.';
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

  static Future<String> readBody(
    HttpClientResponse response, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final buffer = <int>[];
    await for (final chunk in response.timeout(timeout)) {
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
  List<Fields> episodes(Fields title) {
    final stored = (title['Episodes'] as List? ?? []).cast<Fields>();
    final parts = watchParts(title);
    if (parts.isEmpty) return stored;
    final positions = {
      for (final episode in stored) (episode['Season'], episode['Number']),
    };
    final missing = <Fields>[];
    final order = <int, int>{};
    for (final part in parts) {
      final season = (part['Season'] as num?)?.toInt();
      if (season == null) continue;
      order.putIfAbsent(season, () => order.length);
      final released = ((part['Released'] as num?)?.toInt() ?? 0).clamp(
        0,
        2000,
      );
      for (var number = 1; number <= released; number++) {
        if (!positions.add((season, number))) continue;
        missing.add({
          'Key': 'manual:$season:$number',
          'Season': season,
          'Number': number,
          'Minutes': part['Minutes'] ?? 0,
          if (season < 0) 'PartName': part['Name'],
        });
      }
    }
    if (missing.isEmpty) return stored;
    return [...stored, ...missing]..sort((a, b) {
      final aOrder = order[a['Season']] ?? order.length;
      final bOrder = order[b['Season']] ?? order.length;
      final byPart = aOrder.compareTo(bOrder);
      if (byPart != 0) return byPart;
      final bySeason = (a['Season'] as num).compareTo(b['Season'] as num);
      return bySeason != 0
          ? bySeason
          : (a['Number'] as num).compareTo(b['Number'] as num);
    });
  }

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

  int releasedCount(Fields title) => requiredEpisodes(title).length;

  int seen(Fields title) =>
      requiredEpisodes(title)
          .where((e) => watched(title['Id'], e['Key']))
          .length;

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
      return 'Вышло ${releasedCount(title)} · показ продолжается';
    }
    return 'Вышло ${releasedCount(title)} из ${plannedCount(title)}';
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
          ? kind
          : 'Сезон $season';
      return part['Required'] == false ? '$base · необязательно' : base;
    }
    return season == 0
        ? 'Фильм'
        : season >= 1900
        ? '$season'
        : 'Сезон $season';
  }

  void setHapticLevel(int level) {
    final next = level.clamp(0, 3);
    if (hapticLevel == next) return;
    hapticLevel = next;
    hapticStrength = next;
    unawaited(_save());
    _notify();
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
    _records['title/$titleId'] = pack({...current, 'SequelDate': sequelTicks});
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

  ({int total, int remaining, bool incomplete}) queueMinutes() {
    var total = 0;
    var remaining = 0;
    var incomplete = false;
    for (final title in titles) {
      if (category(title) != 'Тайтлы' || title['Demo'] == true) continue;
      final id = title['Id'] as String;
      final done = status(id) == 'done';
      final parts = watchParts(title);
      final bySeason = {for (final part in parts) part['Season']: part};
      final releasedBySeason = <int, int>{};
      final upcomingBySeason = <int, int>{};
      final entries = episodes(title);
      if (entries.isEmpty && parts.isEmpty) incomplete = true;

      for (final episode in entries) {
        final season = (episode['Season'] as num).toInt();
        final part = bySeason[season];
        if (part?['Required'] == false) continue;
        final number = (episode['Number'] as num).toInt();
        final upcoming =
            part != null && number > ((part['Released'] as num?)?.toInt() ?? 0);
        if (upcoming && number > ((part['Total'] as num?)?.toInt() ?? 0)) {
          continue;
        }
        final counts = upcoming ? upcomingBySeason : releasedBySeason;
        counts.update(season, (count) => count + 1, ifAbsent: () => 1);
        final episodeMinutes = (episode['Minutes'] as num?)?.toInt() ?? 0;
        final partMinutes = (part?['Minutes'] as num?)?.toInt() ?? 0;
        final minutes = episodeMinutes > 0 ? episodeMinutes : partMinutes;
        if (minutes > 0) {
          total += minutes;
          if (upcoming || (!done && !watched(id, episode['Key']))) {
            remaining += minutes;
          }
        } else {
          incomplete = true;
        }
      }

      for (final part in parts) {
        if (part['Required'] == false) continue;
        final planned = (part['Total'] as num?)?.toInt() ?? 0;
        final releasedCount = (part['Released'] as num?)?.toInt() ?? 0;
        final upcoming = max(
          0,
          planned - releasedCount - (upcomingBySeason[part['Season']] ?? 0),
        );
        final minutes = (part['Minutes'] as num?)?.toInt() ?? 0;
        if ((planned == 0 && part['Airing'] == true) ||
            (upcoming > 0 && minutes <= 0) ||
            releasedCount > (releasedBySeason[part['Season']] ?? 0)) {
          incomplete = true;
        }
        if (upcoming > 0 && minutes > 0) {
          total += upcoming * minutes;
          remaining += upcoming * minutes;
        }
      }
    }
    return (total: total, remaining: remaining, incomplete: incomplete);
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
    _records['status/$titleId'] =
        value &&
            next(title) == null &&
            !waitsForRelease(title) &&
            releasedCount(title) > 0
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
    if (!persist) {
      _profileIdPending = false;
      storageError = null;
      return _writes;
    }
    final snapshot = jsonEncode({
      'records': _records,
      'baseline': _baseline,
      'address': address,
      'remoteAddress': remoteAddress,
      'key': _key,
      'hubVersion': _hubVersion,
      'hubAvatarRev': _hubAvatarRev,
      'hubOwner': _hubOwner,
      'pendingHubName': _pendingHubName,
      'themeId': themeId,
      'hapticLevel': hapticLevel,
      'profile': {
        'name': profileName,
        'handle': profileHandle,
        'deviceId': _profileDeviceId,
        'deviceName': _profileDeviceName,
      },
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
    _hub.close();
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
  final number = episode['Number'] as int;
  final partName = (episode['PartName'] as String?)?.trim();
  if (partName != null && partName.isNotEmpty) {
    return '$partName · Серия $number';
  }
  final season = episode['Season'] as int;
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
