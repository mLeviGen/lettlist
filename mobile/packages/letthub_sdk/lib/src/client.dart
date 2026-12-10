import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'qr_codec.dart';
import 'storage.dart';

class ApiException implements Exception {
  const ApiException(
    this.statusCode,
    this.code, {
    this.retryAfterSeconds,
    this.conflictVersion,
  });

  final int statusCode;
  final String code;
  final int? retryAfterSeconds;
  final int? conflictVersion;

  String get localizedMessage {
    switch (code) {
      case 'invalid_credentials':
        return 'Неверное имя пользователя или пароль.';
      case 'username_taken':
        return 'Это имя пользователя уже занято.';
      case 'weak_password':
        return 'Пароль слишком простой или короткий (нужно от 8 символов и не совпадать с именем).';
      case 'unknown_app':
        return 'Неизвестное приложение в реестре сервера.';
      case 'invalid_request':
        return 'Некорректные данные запроса.';
      case 'precondition_required':
        return 'Требуется заголовок If-Match с версией документа.';
      case 'payload_too_large':
        return 'Файл или запрос превышает допустимый размер.';
      case 'quota_exceeded':
        return 'Превышена квота хранилища приложения.';
      case 'unauthorized':
      case 'invalid_grant':
        return 'Сессия истекла или отозвана. Войдите снова.';
      case 'forbidden':
        return 'Недостаточно прав для этого действия.';
      case 'not_found':
        return 'Объект не найден.';
      case 'invalid_code':
        return 'Код или QR недействителен, либо срок его действия истёк.';
      case 'slow_down':
        return 'Слишком частые запросы. Подождите пару секунд.';
      case 'denied':
        return 'Вход отклонён.';
      case 'expired':
        return 'Срок действия запроса истёк.';
      case 'consumed':
        return 'Запрос уже был использован.';
      case 'already_decided':
        return 'Решение по этому входу уже принято.';
      case 'conflict':
        return conflictVersion != null
            ? 'Конфликт версий: актуальная версия $conflictVersion.'
            : 'Конфликт версий документа.';
      case 'email_taken':
        return 'Эта почта уже привязана к другому аккаунту.';
      case 'mail_not_configured':
        return 'На сервере не настроена отправка писем.';
      case 'rate_limited':
        return retryAfterSeconds != null && retryAfterSeconds! > 0
            ? 'Слишком много попыток. Повторите через $retryAfterSeconds с.'
            : 'Слишком много попыток. Повторите позже.';
      case 'busy':
        return 'Сервер перегружен, попробуйте через несколько секунд.';
      case 'invalid_image':
        return 'Допускаются только PNG или JPEG до 256 КиБ.';
      case 'unsupported_media_type':
        return 'Неподдерживаемый формат файла.';
      case 'unsupported_encoding':
        return 'Неподдерживаемый тип сжатия запроса.';
      case 'network_error':
        return 'Не удалось подключиться к серверу LettHub.';
      case 'invalid_response':
        return 'Сервер вернул некорректный ответ.';
      default:
        return 'Ошибка сервера ($code).';
    }
  }

  @override
  String toString() => 'ApiException($statusCode: $code)';
}

class AvatarFetchResult {
  const AvatarFetchResult({
    required this.notModified,
    required this.notFound,
    this.bytes,
    this.mime,
    this.rev,
  });

  final bool notModified;
  final bool notFound;
  final Uint8List? bytes;
  final String? mime;
  final int? rev;
}

class DeviceMetadata {
  const DeviceMetadata({required this.name, required this.platform});

  final String name;
  final String platform;

  static DeviceMetadata detect({String appLabel = 'LettHub'}) {
    var plat = 'dart';
    try {
      plat = Platform.operatingSystem;
    } on Object {
      plat = 'dart';
    }
    var host = appLabel;
    try {
      final h = Platform.localHostname.trim();
      if (h.isNotEmpty) {
        host = h.length > 48 ? h.substring(0, 48) : h;
      }
    } on Object {
      host = appLabel;
    }
    return DeviceMetadata(name: '$appLabel ($host)', platform: plat);
  }
}

class LettHubClient {
  LettHubClient({
    required this.appId,
    required this.storage,
    http.Client? httpClient,
    DateTime Function()? now,
    DeviceMetadata? deviceMetadata,
    this.onSessionExpired,
  }) : _http = httpClient ?? http.Client(),
       _ownsHttp = httpClient == null,
       _now = now ?? DateTime.now,
       _deviceMetadata =
           deviceMetadata ?? DeviceMetadata.detect(appLabel: appId) {
    if (!appIdPattern.hasMatch(appId)) {
      throw ArgumentError.value(appId, 'appId', 'Invalid LettHub app id');
    }
  }

  static final RegExp appIdPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,31}$');
  static const Duration requestTimeout = Duration(seconds: 15);
  static const int _proactiveRefreshWindowMs = 60 * 1000;

  final String appId;
  final SessionStorage storage;
  final http.Client _http;
  final bool _ownsHttp;
  final DateTime Function() _now;
  final DeviceMetadata _deviceMetadata;
  final void Function()? onSessionExpired;

  String _serverUrl = ServerUrlValidator.defaultUrl;
  Tokens? _tokens;
  Future<Tokens>? _refreshInFlight;

  String get serverUrl => _serverUrl;
  Tokens? get currentTokens => _tokens;

  Future<Tokens?> init() async {
    _serverUrl = await storage.readServerUrl();
    _tokens = await storage.readTokens();
    return _tokens;
  }

  Future<void> setServerUrl(String rawUrl) async {
    final normalized = ServerUrlValidator.normalize(rawUrl);
    if (normalized == null) {
      throw const ApiException(400, 'invalid_request');
    }
    _serverUrl = normalized;
    await storage.writeServerUrl(normalized);
  }

  void close() {
    if (_ownsHttp) {
      _http.close();
    }
  }

  Future<Map<String, dynamic>> _deviceJson([List<String>? lanUrls]) async {
    final id = await storage.readOrCreateDeviceId();
    return {
      'id': id,
      'name': _deviceMetadata.name,
      'platform': _deviceMetadata.platform,
      'lanUrls': ?lanUrls,
    };
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse(_serverUrl);
    return base.replace(
      path: path,
      queryParameters: (query != null && query.isNotEmpty) ? query : null,
    );
  }

  Future<AuthSession> register({
    required String username,
    required String password,
    String? displayName,
    List<String>? lanUrls,
  }) async {
    final device = await _deviceJson(lanUrls);
    final body = <String, dynamic>{
      'username': username.trim(),
      'password': password,
      if (displayName != null && displayName.trim().isNotEmpty)
        'displayName': displayName.trim(),
      'app': appId,
      'device': device,
    };
    final json = await _sendJson(
      'POST',
      '/api/auth/register',
      body: body,
      authRequired: false,
    );
    final session = AuthSession.fromJson(json);
    await _storeTokens(session.tokens);
    return session;
  }

  Future<AuthSession> login({
    required String username,
    required String password,
    List<String>? lanUrls,
  }) async {
    final device = await _deviceJson(lanUrls);
    final json = await _sendJson(
      'POST',
      '/api/auth/login',
      body: {
        'username': username.trim(),
        'password': password,
        'app': appId,
        'device': device,
      },
      authRequired: false,
    );
    final session = AuthSession.fromJson(json);
    await _storeTokens(session.tokens);
    return session;
  }

  /// Trades an old bridge (legacy) token for a normal session of [appId] and
  /// stores the new tokens. The legacy token is consumed by the server; the
  /// caller deletes its own copy afterwards. A 401 means the token is no
  /// longer valid and the user has to log in again.
  Future<AuthSession> exchangeLegacyToken({
    required String legacyToken,
    List<String>? lanUrls,
  }) async {
    final device = await _deviceJson(lanUrls);
    final json = await _sendJson(
      'POST',
      '/api/auth/legacy-exchange',
      body: {'legacyToken': legacyToken, 'app': appId, 'device': device},
      authRequired: false,
    );
    final session = AuthSession.fromJson(json);
    await _storeTokens(session.tokens);
    return session;
  }

  Future<AuthSession> redeemPair({
    String? code,
    String? secret,
    List<String>? lanUrls,
  }) async {
    final device = await _deviceJson(lanUrls);
    final json = await _sendJson(
      'POST',
      '/api/pair/redeem',
      body: {
        if (code != null && code.isNotEmpty) 'code': code,
        if (secret != null && secret.isNotEmpty) 'secret': secret,
        'app': appId,
        'device': device,
      },
      authRequired: false,
    );
    final session = AuthSession.fromJson(json);
    await _storeTokens(session.tokens);
    return session;
  }

  Future<void> logout() async {
    try {
      await _sendVoid('POST', '/api/auth/logout');
    } finally {
      await _clearSession(notify: false);
    }
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) => _sendVoid(
    'POST',
    '/api/auth/password',
    body: {'currentPassword': currentPassword, 'newPassword': newPassword},
  );

  Future<User> getMe() async {
    final json = await _sendJson('GET', '/api/me');
    return User.fromJson(json);
  }

  Future<User> updateDisplayName(String displayName) async {
    final json = await _sendJson(
      'PATCH',
      '/api/me',
      body: {'displayName': displayName.trim()},
    );
    return User.fromJson(json);
  }

  Future<AvatarFetchResult> getAvatar({int? ifNoneMatchRev}) async {
    final headers = <String, String>{};
    if (ifNoneMatchRev != null && ifNoneMatchRev > 0) {
      headers['If-None-Match'] = '"$ifNoneMatchRev"';
    }
    final resp = await _authorizedRequest(
      method: 'GET',
      uri: _uri('/api/me/avatar'),
      extraHeaders: headers,
    );
    if (resp.statusCode == 304) {
      return const AvatarFetchResult(notModified: true, notFound: false);
    }
    if (resp.statusCode == 404) {
      return const AvatarFetchResult(notModified: false, notFound: true);
    }
    if (resp.statusCode != 200) {
      throw _decodeError(resp);
    }
    return AvatarFetchResult(
      notModified: false,
      notFound: false,
      bytes: resp.bodyBytes,
      mime: resp.headers['content-type'],
      rev: _parseETag(resp.headers['etag']),
    );
  }

  Future<int> putAvatar(Uint8List bytes) async {
    final mime = AvatarValidator.detectMime(bytes);
    if (mime == null) {
      throw const ApiException(400, 'invalid_image');
    }
    final resp = await _authorizedRequest(
      method: 'PUT',
      uri: _uri('/api/me/avatar'),
      extraHeaders: {'Content-Type': mime},
      rawBody: bytes,
    );
    if (resp.statusCode != 200) {
      throw _decodeError(resp);
    }
    final decoded = _decodeJsonMap(resp.bodyBytes);
    return (decoded['avatarRev'] as num).toInt();
  }

  Future<void> deleteAvatar() => _sendVoid('DELETE', '/api/me/avatar');

  Future<List<Device>> listDevices() async {
    final list = await _sendJsonList('GET', '/api/devices');
    return list
        .map((e) => Device.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<Device> updateCurrentDevice({
    String? name,
    String? platform,
    List<String>? lanUrls,
  }) async {
    final json = await _sendJson(
      'PUT',
      '/api/devices/current',
      body: {'name': ?name, 'platform': ?platform, 'lanUrls': ?lanUrls},
    );
    return Device.fromJson(json);
  }

  Future<void> revokeDevice(String deviceId) =>
      _sendVoid('DELETE', '/api/devices/${Uri.encodeComponent(deviceId)}');

  Future<List<LinkedApp>> listApps() async {
    final list = await _sendJsonList('GET', '/api/apps');
    return list
        .map((e) => LinkedApp.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<void> revokeApp(String targetAppId) =>
      _sendVoid('DELETE', '/api/apps/${Uri.encodeComponent(targetAppId)}');

  Future<PairCode> createPairCode({List<String>? lanUrls}) async {
    final json = await _sendJson(
      'POST',
      '/api/pair/code',
      body: lanUrls != null ? {'lanUrls': lanUrls} : null,
    );
    return PairCode.fromJson(json);
  }

  Future<LoginRequestCreated> createLoginRequest({
    List<String>? lanUrls,
  }) async {
    final device = await _deviceJson(lanUrls);
    final json = await _sendJson(
      'POST',
      '/api/login-requests',
      body: {'app': appId, 'device': device},
      authRequired: false,
    );
    return LoginRequestCreated.fromJson(json);
  }

  Future<LoginPollResult> pollLoginRequest({
    required String requestId,
    required String pollToken,
  }) async {
    final resp = await _rawRequest(
      method: 'POST',
      uri: _uri('/api/login-requests/poll'),
      headers: const {'Content-Type': 'application/json'},
      bodyBytes: utf8.encode(
        jsonEncode({'requestId': requestId, 'pollToken': pollToken}),
      ),
    );
    if (resp.statusCode == 202) {
      return const LoginPollResult(pending: true);
    }
    if (resp.statusCode != 200) {
      throw _decodeError(resp);
    }
    final session = AuthSession.fromJson(_decodeJsonMap(resp.bodyBytes));
    await _storeTokens(session.tokens);
    return LoginPollResult(pending: false, session: session);
  }

  Future<LoginApproveInfo> getLoginApproveInfo(String approveToken) async {
    final json = await _sendJson(
      'GET',
      '/api/login-requests/approve-info',
      query: {'t': approveToken},
    );
    return LoginApproveInfo.fromJson(json);
  }

  Future<void> decideLoginRequest({
    required String approveToken,
    required bool approve,
  }) => _sendVoid(
    'POST',
    '/api/login-requests/approve',
    body: {'approveToken': approveToken, 'approve': approve},
  );

  Future<OAuthTokenResponse> exchangeAuthorizationCode({
    required String code,
    required String redirectUri,
    required String codeVerifier,
  }) async {
    final resp = await _rawRequest(
      method: 'POST',
      uri: _uri('/oauth/token'),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      bodyBytes: utf8.encode(
        Uri(
          queryParameters: {
            'grant_type': 'authorization_code',
            'code': code,
            'redirect_uri': redirectUri,
            'client_id': appId,
            'code_verifier': codeVerifier,
          },
        ).query,
      ),
    );
    if (resp.statusCode != 200) {
      throw _decodeError(resp);
    }
    return OAuthTokenResponse.fromJson(_decodeJsonMap(resp.bodyBytes));
  }

  Future<OAuthTokenResponse> refreshOAuthToken({
    required String refreshToken,
  }) async {
    final resp = await _rawRequest(
      method: 'POST',
      uri: _uri('/oauth/token'),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      bodyBytes: utf8.encode(
        Uri(
          queryParameters: {
            'grant_type': 'refresh_token',
            'refresh_token': refreshToken,
            'client_id': appId,
          },
        ).query,
      ),
    );
    if (resp.statusCode != 200) {
      throw _decodeError(resp);
    }
    return OAuthTokenResponse.fromJson(_decodeJsonMap(resp.bodyBytes));
  }

  Future<void> revokeOAuthToken(String token) async {
    final resp = await _rawRequest(
      method: 'POST',
      uri: _uri('/oauth/revoke'),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      bodyBytes: utf8.encode(
        Uri(queryParameters: {'token': token, 'client_id': appId}).query,
      ),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw _decodeError(resp);
    }
  }

  Future<List<DocInfo>> listDocs({String? targetAppId}) async {
    final resolvedApp = targetAppId ?? appId;
    final json = await _sendJson(
      'GET',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/docs',
    );
    final raw = json['docs'] as List<dynamic>? ?? const [];
    return raw
        .map((e) => DocInfo.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<DocPayload> getDoc(String name, {String? targetAppId}) async {
    final resolvedApp = targetAppId ?? appId;
    final json = await _sendJson(
      'GET',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/docs/${Uri.encodeComponent(name)}',
    );
    return DocPayload.fromJson(json);
  }

  Future<DocFetchResult> getDocIfModified(
    String name, {
    int? ifNoneMatchVersion,
    String? targetAppId,
  }) async {
    final resolvedApp = targetAppId ?? appId;
    final headers = <String, String>{};
    if (ifNoneMatchVersion != null) {
      headers['If-None-Match'] = '"$ifNoneMatchVersion"';
    }
    final resp = await _authorizedRequest(
      method: 'GET',
      uri: _uri(
        '/api/data/${Uri.encodeComponent(resolvedApp)}/docs/${Uri.encodeComponent(name)}',
      ),
      extraHeaders: headers,
    );
    if (resp.statusCode == 304) {
      return const DocFetchResult(notModified: true);
    }
    if (resp.statusCode != 200) {
      throw _decodeError(resp);
    }
    return DocFetchResult(
      notModified: false,
      doc: DocPayload.fromJson(_decodeJsonMap(resp.bodyBytes)),
    );
  }

  Future<int> putDoc({
    required String name,
    required Object? doc,
    required int ifMatchVersion,
    String? targetAppId,
    bool gzipBody = false,
  }) async {
    final resolvedApp = targetAppId ?? appId;
    final raw = utf8.encode(jsonEncode({'doc': doc}));
    final bodyBytes = Uint8List.fromList(gzipBody ? gzip.encode(raw) : raw);
    final resp = await _authorizedRequest(
      method: 'PUT',
      uri: _uri(
        '/api/data/${Uri.encodeComponent(resolvedApp)}/docs/${Uri.encodeComponent(name)}',
      ),
      extraHeaders: {
        'Content-Type': 'application/json',
        'If-Match': '"$ifMatchVersion"',
        if (gzipBody) 'Content-Encoding': 'gzip',
      },
      rawBody: bodyBytes,
    );
    if (resp.statusCode != 200) {
      throw _decodeError(resp);
    }
    return (_decodeJsonMap(resp.bodyBytes)['version'] as num).toInt();
  }

  Future<void> deleteDoc({
    required String name,
    required int ifMatchVersion,
    String? targetAppId,
  }) {
    final resolvedApp = targetAppId ?? appId;
    return _sendVoid(
      'DELETE',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/docs/${Uri.encodeComponent(name)}',
      headers: {'If-Match': '"$ifMatchVersion"'},
    );
  }

  Future<DocPayload> syncDoc({
    required String name,
    required FutureOr<Object?> Function(DocPayload? remote) merge,
    String? targetAppId,
    int maxAttempts = 5,
    bool gzipBody = false,
  }) async {
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'must be >= 1');
    }
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      DocPayload? remote;
      try {
        remote = await getDoc(name, targetAppId: targetAppId);
      } on ApiException catch (e) {
        if (e.statusCode != 404) {
          rethrow;
        }
      }
      final merged = await merge(remote);
      try {
        final nextVersion = await putDoc(
          name: name,
          doc: merged,
          ifMatchVersion: remote?.version ?? 0,
          targetAppId: targetAppId,
          gzipBody: gzipBody,
        );
        return DocPayload(
          version: nextVersion,
          updatedAt: _now().millisecondsSinceEpoch,
          doc: merged,
        );
      } on ApiException catch (e) {
        if (e.statusCode == 409 && attempt + 1 < maxAttempts) {
          continue;
        }
        rethrow;
      }
    }
    throw StateError('unreachable');
  }

  Future<List<HistoryEntry>> getDocHistory(
    String name, {
    String? targetAppId,
  }) async {
    final resolvedApp = targetAppId ?? appId;
    final json = await _sendJson(
      'GET',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/docs/${Uri.encodeComponent(name)}/history',
    );
    final raw = json['versions'] as List<dynamic>? ?? const [];
    return raw
        .map((e) => HistoryEntry.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<DocPayload> getDocHistoryVersion(
    String name,
    int version, {
    String? targetAppId,
  }) async {
    final resolvedApp = targetAppId ?? appId;
    final json = await _sendJson(
      'GET',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/docs/${Uri.encodeComponent(name)}/history/$version',
    );
    return DocPayload.fromJson(json);
  }

  Future<int> restoreDoc({
    required String name,
    required int targetVersion,
    required int currentVersion,
    String? targetAppId,
  }) async {
    final resolvedApp = targetAppId ?? appId;
    final json = await _sendJson(
      'POST',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/docs/${Uri.encodeComponent(name)}/restore',
      headers: {'If-Match': '"$currentVersion"'},
      body: {'version': targetVersion},
    );
    return (json['version'] as num).toInt();
  }

  Future<KVPage> listKV({
    String? targetAppId,
    String? prefix,
    String? after,
    int limit = 100,
  }) async {
    final resolvedApp = targetAppId ?? appId;
    final json = await _sendJson(
      'GET',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/kv',
      query: {
        if (prefix != null && prefix.isNotEmpty) 'prefix': prefix,
        if (after != null && after.isNotEmpty) 'after': after,
        'limit': '$limit',
      },
    );
    return KVPage.fromJson(json);
  }

  Future<KVPayload> getKV(String key, {String? targetAppId}) async {
    final resolvedApp = targetAppId ?? appId;
    final json = await _sendJson(
      'GET',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/kv/${Uri.encodeComponent(key)}',
    );
    return KVPayload.fromJson(json);
  }

  Future<int> putKV({
    required String key,
    required Object? value,
    int? ifMatchVersion,
    String? targetAppId,
  }) async {
    final resolvedApp = targetAppId ?? appId;
    final json = await _sendJson(
      'PUT',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/kv/${Uri.encodeComponent(key)}',
      headers: {if (ifMatchVersion != null) 'If-Match': '"$ifMatchVersion"'},
      body: {'value': value},
    );
    return (json['version'] as num).toInt();
  }

  Future<void> deleteKV(
    String key, {
    int? ifMatchVersion,
    String? targetAppId,
  }) {
    final resolvedApp = targetAppId ?? appId;
    return _sendVoid(
      'DELETE',
      '/api/data/${Uri.encodeComponent(resolvedApp)}/kv/${Uri.encodeComponent(key)}',
      headers: {if (ifMatchVersion != null) 'If-Match': '"$ifMatchVersion"'},
    );
  }

  Future<AuditPage> listAudit({
    int? before,
    int? beforeId,
    int limit = 50,
  }) async {
    final json = await _sendJson(
      'GET',
      '/api/audit',
      query: {
        if (before != null) 'before': '$before',
        if (beforeId != null) 'beforeId': '$beforeId',
        'limit': '$limit',
      },
    );
    return AuditPage.fromJson(json);
  }

  Future<void> setRecoveryEmail({
    required String email,
    required String currentPassword,
  }) => _sendVoid(
    'POST',
    '/api/me/email',
    body: {'email': email.trim(), 'currentPassword': currentPassword},
  );

  Future<void> deleteRecoveryEmail({required String currentPassword}) =>
      _sendVoid(
        'DELETE',
        '/api/me/email',
        body: {'currentPassword': currentPassword},
      );

  Future<void> verifyEmailToken(String token) => _sendVoid(
    'POST',
    '/api/auth/email/verify',
    body: {'token': token.trim()},
    authRequired: false,
  );

  Future<void> requestPasswordReset(String identifier) => _sendVoid(
    'POST',
    '/api/auth/password/reset-request',
    body: {'identifier': identifier.trim()},
    authRequired: false,
  );

  Future<void> resetPassword({
    required String token,
    required String newPassword,
  }) => _sendVoid(
    'POST',
    '/api/auth/password/reset',
    body: {'token': token.trim(), 'newPassword': newPassword},
    authRequired: false,
  );

  Future<void> _storeTokens(Tokens tokens) async {
    _tokens = tokens;
    await storage.writeTokens(tokens);
  }

  Future<void> _clearSession({required bool notify}) async {
    _tokens = null;
    await storage.clearTokens();
    if (notify) {
      onSessionExpired?.call();
    }
  }

  Future<Tokens> _ensureFreshTokens() async {
    final tok = _tokens;
    if (tok == null) {
      throw const ApiException(401, 'unauthorized');
    }
    final nowMs = _now().millisecondsSinceEpoch;
    if (tok.accessExpiresAt - nowMs <= _proactiveRefreshWindowMs) {
      return _refreshSingleFlight(tok.refreshToken);
    }
    return tok;
  }

  Future<Tokens> _refreshSingleFlight(String failedRefreshToken) async {
    final active = _refreshInFlight;
    if (active != null) {
      return active;
    }
    final current = _tokens;
    if (current != null && current.refreshToken != failedRefreshToken) {
      return current;
    }
    final fut = _doRefresh(failedRefreshToken);
    _refreshInFlight = fut;
    try {
      return await fut;
    } finally {
      if (identical(_refreshInFlight, fut)) {
        _refreshInFlight = null;
      }
    }
  }

  Future<Tokens> _doRefresh(String refreshToken) async {
    final resp = await _rawRequest(
      method: 'POST',
      uri: _uri('/api/auth/token'),
      headers: const {'Content-Type': 'application/json'},
      bodyBytes: utf8.encode(
        jsonEncode({
          'grantType': 'refresh_token',
          'refreshToken': refreshToken,
        }),
      ),
    );
    if (resp.statusCode != 200) {
      final err = _decodeError(resp);
      if (err.statusCode == 401) {
        await _clearSession(notify: true);
      }
      throw err;
    }
    final next = Tokens.fromJson(_decodeJsonMap(resp.bodyBytes));
    await _storeTokens(next);
    return next;
  }

  Future<http.Response> _authorizedRequest({
    required String method,
    required Uri uri,
    Map<String, String>? extraHeaders,
    Uint8List? rawBody,
  }) async {
    final tok = await _ensureFreshTokens();
    final firstHeaders = <String, String>{
      ...?extraHeaders,
      'Authorization': 'Bearer ${tok.accessToken}',
    };
    final first = await _rawRequest(
      method: method,
      uri: uri,
      headers: firstHeaders,
      bodyBytes: rawBody,
    );
    if (first.statusCode != 401) {
      return first;
    }
    final err = _decodeError(first);
    if (err.code != 'unauthorized') {
      throw err;
    }
    final refreshed = await _refreshSingleFlight(tok.refreshToken);
    final retryHeaders = <String, String>{
      ...?extraHeaders,
      'Authorization': 'Bearer ${refreshed.accessToken}',
    };
    return _rawRequest(
      method: method,
      uri: uri,
      headers: retryHeaders,
      bodyBytes: rawBody,
    );
  }

  Future<http.Response> _rawRequest({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    List<int>? bodyBytes,
  }) async {
    try {
      final req = http.Request(method, uri)..followRedirects = false;
      if (headers != null) {
        req.headers.addAll(headers);
      }
      if (bodyBytes != null) {
        req.bodyBytes = bodyBytes;
      }
      final streamed = await _http.send(req).timeout(requestTimeout);
      return await http.Response.fromStream(streamed).timeout(requestTimeout);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(0, 'network_error');
    } on http.ClientException {
      throw const ApiException(0, 'network_error');
    } on SocketException {
      throw const ApiException(0, 'network_error');
    }
  }

  Future<http.Response> _dispatch({
    required String method,
    required String path,
    Map<String, String>? query,
    Map<String, String>? headers,
    Object? body,
    bool authRequired = true,
  }) async {
    final reqHeaders = <String, String>{...?headers};
    Uint8List? encoded;
    if (body != null) {
      reqHeaders['Content-Type'] = 'application/json';
      encoded = Uint8List.fromList(utf8.encode(jsonEncode(body)));
    }
    final uri = _uri(path, query);
    final resp = authRequired
        ? await _authorizedRequest(
            method: method,
            uri: uri,
            extraHeaders: reqHeaders,
            rawBody: encoded,
          )
        : await _rawRequest(
            method: method,
            uri: uri,
            headers: reqHeaders,
            bodyBytes: encoded,
          );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw _decodeError(resp);
    }
    return resp;
  }

  Future<void> _sendVoid(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
    Object? body,
    bool authRequired = true,
  }) async {
    await _dispatch(
      method: method,
      path: path,
      query: query,
      headers: headers,
      body: body,
      authRequired: authRequired,
    );
  }

  Future<Map<String, dynamic>> _sendJson(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
    Object? body,
    bool authRequired = true,
  }) async {
    final resp = await _dispatch(
      method: method,
      path: path,
      query: query,
      headers: headers,
      body: body,
      authRequired: authRequired,
    );
    return _decodeJsonMap(resp.bodyBytes);
  }

  Future<List<dynamic>> _sendJsonList(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
    Object? body,
  }) async {
    final resp = await _dispatch(
      method: method,
      path: path,
      query: query,
      headers: headers,
      body: body,
      authRequired: true,
    );
    try {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is List<dynamic>) {
        return decoded;
      }
    } on FormatException {
      // handled below
    }
    throw const ApiException(500, 'invalid_response');
  }

  Map<String, dynamic> _decodeJsonMap(Uint8List bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } on FormatException {
      // handled below
    }
    throw const ApiException(500, 'invalid_response');
  }

  ApiException _decodeError(http.Response resp) {
    var code = 'http_${resp.statusCode}';
    int? conflictVersion;
    try {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        if (decoded['error'] is String &&
            (decoded['error'] as String).isNotEmpty) {
          code = decoded['error'] as String;
        }
        if (decoded['version'] is num) {
          conflictVersion = (decoded['version'] as num).toInt();
        }
      }
    } on Object {
      // keep fallback status code
    }
    final retryAfter = int.tryParse(resp.headers['retry-after'] ?? '');
    return ApiException(
      resp.statusCode,
      code,
      retryAfterSeconds: retryAfter,
      conflictVersion: conflictVersion,
    );
  }

  int? _parseETag(String? etag) {
    if (etag == null) return null;
    final clean = etag.trim().replaceAll('"', '').replaceFirst('W/', '');
    return int.tryParse(clean);
  }
}
