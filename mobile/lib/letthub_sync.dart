import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:letthub_sdk/letthub_sdk.dart';

import 'l10n.dart';
import 'local_images.dart';

class LettListSecureStorage implements SessionStorage {
  LettListSecureStorage({
    required this.deviceIdProvider,
    FlutterSecureStorage? storage,
  }) : _hasCustomStorage = storage != null,
       _storage = storage ?? const FlutterSecureStorage();

  static const _tokensKey = 'lettlist.letthub.tokens.v1';
  static const _serverUrlKey = 'lettlist.letthub.server_url.v1';

  final String Function() deviceIdProvider;
  final bool _hasCustomStorage;
  final FlutterSecureStorage _storage;
  final Map<String, String> _fallback = {};

  bool get _useFallbackOnly =>
      !_hasCustomStorage && Platform.environment.containsKey('FLUTTER_TEST');

  Future<String?> _readKey(String key) async {
    if (_useFallbackOnly) {
      return _fallback[key];
    }
    return _storage.read(key: key);
  }

  Future<void> _writeKey(String key, String value) async {
    if (_useFallbackOnly) {
      _fallback[key] = value;
      return;
    }
    await _storage.write(key: key, value: value);
  }

  Future<void> _deleteKey(String key) async {
    if (_useFallbackOnly) {
      _fallback.remove(key);
      return;
    }
    await _storage.delete(key: key);
  }

  @override
  Future<Tokens?> readTokens() async {
    final raw = await _readKey(_tokensKey);
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return Tokens.fromJson(decoded);
      }
    } on Object {
      await _deleteKey(_tokensKey);
    }
    return null;
  }

  @override
  Future<void> writeTokens(Tokens tokens) =>
      _writeKey(_tokensKey, jsonEncode(tokens.toJson()));

  @override
  Future<void> clearTokens() => _deleteKey(_tokensKey);

  @override
  Future<String> readOrCreateDeviceId() async {
    final current = deviceIdProvider().trim();
    if (RegExp(r'^[A-Za-z0-9._:-]{1,64}$').hasMatch(current)) {
      return current;
    }
    return generateClientDeviceId();
  }

  @override
  Future<String> readServerUrl() async {
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      return ServerUrlValidator.defaultUrl;
    }
    final raw = await _readKey(_serverUrlKey);
    if (raw == null) {
      return ServerUrlValidator.defaultUrl;
    }
    return ServerUrlValidator.normalize(raw) ?? ServerUrlValidator.defaultUrl;
  }

  @override
  Future<void> writeServerUrl(String url) => _writeKey(_serverUrlKey, url);
}

typedef LettHubSyncOutcome = ({
  bool notModified,
  int version,
  Map<String, String>? finalRecords,
  bool published,
});

class LettHubSyncAdapter {
  static DeviceMetadata _detectDeviceMetadata() {
    var plat = 'dart';
    try {
      plat = Platform.operatingSystem;
    } on Object {
      plat = 'dart';
    }
    var host = '';
    try {
      host = Platform.localHostname.trim();
    } on Object {
      host = '';
    }
    final lower = host.toLowerCase();
    if (host.isEmpty ||
        lower == 'localhost' ||
        lower == '127.0.0.1' ||
        lower == '::1') {
      final fallback = Platform.isAndroid
          ? 'Android'
          : (Platform.isIOS ? 'iPhone' : plat);
      return DeviceMetadata(name: 'LettList ($fallback)', platform: plat);
    }
    if (host.length > 48) host = host.substring(0, 48);
    return DeviceMetadata(name: 'LettList ($host)', platform: plat);
  }

  LettHubSyncAdapter({
    required SessionStorage storage,
    http.Client? httpClient,
    VoidCallback? onSessionExpired,
  }) : _client = LettHubClient(
         appId: 'lettlist',
         storage: storage,
         httpClient: httpClient,
         deviceMetadata: _detectDeviceMetadata(),
         onSessionExpired: onSessionExpired,
       );

  static const String docName = 'library';

  final LettHubClient _client;
  User? user;

  bool get connected => _client.currentTokens != null;
  String get serverUrl => _client.serverUrl;
  Tokens? get currentTokens => _client.currentTokens;

  Future<void> init() async {
    await _client.init();
  }

  Future<void> _applyServerUrlIfGiven(String? rawUrl) async {
    if (rawUrl == null || rawUrl.trim().isEmpty) return;
    if (!Platform.environment.containsKey('FLUTTER_TEST') &&
        ServerUrlValidator.normalize(rawUrl) != ServerUrlValidator.defaultUrl) {
      throw FormatException(
        tr('Для LettID используется https://hub.lettcups.top.'),
      );
    }
    await _client.setServerUrl(rawUrl);
  }

  Future<AuthSession> login({
    required String username,
    required String password,
    String? serverUrl,
  }) async {
    await _applyServerUrlIfGiven(serverUrl);
    final session = await _client.login(username: username, password: password);
    user = session.user;
    return session;
  }

  Future<AuthSession> register({
    required String username,
    required String password,
    String? displayName,
    String? serverUrl,
  }) async {
    await _applyServerUrlIfGiven(serverUrl);
    final session = await _client.register(
      username: username,
      password: password,
      displayName: displayName,
    );
    user = session.user;
    return session;
  }

  Future<AuthSession> redeemPair({
    String? code,
    String? secret,
    String? serverUrl,
  }) async {
    await _applyServerUrlIfGiven(serverUrl);
    final session = await _client.redeemPair(code: code, secret: secret);
    user = session.user;
    return session;
  }

  Future<void> logout() async {
    try {
      if (connected) {
        await _client.logout();
      }
    } finally {
      user = null;
    }
  }

  Future<User> fetchProfile() async {
    final loaded = await _client.getMe();
    user = loaded;
    return loaded;
  }

  Future<User> updateDisplayName(String displayName) async {
    final updated = await _client.updateDisplayName(displayName);
    user = updated;
    return updated;
  }

  Future<AvatarFetchResult> fetchAvatar({int? ifNoneMatchRev}) =>
      _client.getAvatar(ifNoneMatchRev: ifNoneMatchRev);

  Future<int> uploadAvatar(Uint8List bytes) => _client.putAvatar(bytes);

  Future<void> deleteAvatar() => _client.deleteAvatar();

  Future<List<Device>> listDevices() => _client.listDevices();

  Future<void> revokeDevice(String deviceId) => _client.revokeDevice(deviceId);

  Future<Device> updateCurrentDevice({String? name}) =>
      _client.updateCurrentDevice(name: name);

  Future<PairCode> createPairCode() => _client.createPairCode();

  Future<List<DocInfo>> listDocs() => _client.listDocs();

  Future<Uint8List?> downloadLocalImage(String docName) async {
    late final DocPayload fetched;
    try {
      fetched = await _client.getDoc(docName);
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
    final doc = fetched.doc;
    if (doc is! Map) return null;
    final rawData = doc['data'];
    if (rawData is! String || rawData.isEmpty) return null;
    final Uint8List bytes;
    try {
      bytes = base64Decode(rawData);
    } on FormatException {
      return null;
    }
    if (LocalImageStore.detectExtension(bytes) == null) return null;
    return bytes;
  }

  Future<bool> uploadLocalImage({
    required String docName,
    required String uri,
    required Uint8List bytes,
    required String mime,
  }) async {
    try {
      await _client.putDoc(
        name: docName,
        doc: {
          'v': 1,
          'uri': uri,
          'mime': mime,
          'data': base64Encode(bytes),
        },
        ifMatchVersion: 0,
        gzipBody: true,
      );
      return true;
    } on ApiException catch (e) {
      if (e.statusCode == 409) return true;
      if (e.statusCode == 413) return false;
      rethrow;
    }
  }

  Future<void> deleteDocQuietly(String docName, int version) async {
    try {
      await _client.deleteDoc(name: docName, ifMatchVersion: version);
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.statusCode == 409) return;
      rethrow;
    }
  }

  Future<LettHubSyncOutcome> syncRecords({
    required int? cachedVersion,
    required bool canUseNotModified,
    required Map<String, String> Function(Map<String, String> remote) buildNext,
  }) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      final useEtag =
          attempt == 0 &&
          canUseNotModified &&
          cachedVersion != null &&
          cachedVersion > 0;

      late final DocFetchResult fetched;
      try {
        fetched = await _client.getDocIfModified(
          docName,
          ifNoneMatchVersion: useEtag ? cachedVersion : null,
        );
      } on ApiException catch (e) {
        if (e.statusCode != 404) rethrow;
        fetched = const DocFetchResult(notModified: false, doc: null);
      }

      if (fetched.notModified) {
        return (
          notModified: true,
          version: cachedVersion!,
          finalRecords: null,
          published: false,
        );
      }

      final remoteVersion = fetched.doc?.version ?? 0;
      final remoteRecords = _extractRecords(fetched.doc?.doc);
      final next = buildNext(remoteRecords);
      final shouldPublish = !mapEquals(next, remoteRecords);

      if (!shouldPublish) {
        return (
          notModified: false,
          version: remoteVersion,
          finalRecords: next,
          published: false,
        );
      }

      try {
        final writtenVersion = await _client.putDoc(
          name: docName,
          doc: {'records': next},
          ifMatchVersion: remoteVersion,
          gzipBody: true,
        );
        return (
          notModified: false,
          version: writtenVersion,
          finalRecords: next,
          published: true,
        );
      } on ApiException catch (e) {
        if (e.statusCode == 409 && attempt < 3) {
          continue;
        }
        rethrow;
      }
    }
    throw const ApiException(409, 'conflict');
  }

  static Map<String, String> _extractRecords(Object? doc) {
    if (doc == null) return const {};
    if (doc is! Map) {
      throw FormatException(
        tr('Сервер LettHub вернул некорректный формат библиотеки.'),
      );
    }
    final rawRecords = doc['records'];
    if (rawRecords == null) return const {};
    if (rawRecords is! Map) {
      throw FormatException(
        tr('Сервер LettHub вернул некорректный формат записей библиотеки.'),
      );
    }
    final out = <String, String>{};
    for (final entry in rawRecords.entries) {
      if (entry.key is String && entry.value is String) {
        out[entry.key as String] = entry.value as String;
      }
    }
    return out;
  }

  void close() => _client.close();

  static bool get isTestEnvironment =>
      Platform.environment.containsKey('FLUTTER_TEST');
}
