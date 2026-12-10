class User {
  const User({
    required this.id,
    required this.username,
    required this.displayName,
    required this.avatarRev,
    required this.localSyncKey,
    required this.createdAt,
    this.email,
    this.emailVerifiedAt,
  });

  final String id;
  final String username;
  final String displayName;
  final int avatarRev;
  final String localSyncKey;
  final String? email;
  final int? emailVerifiedAt;
  final int createdAt;

  bool get hasEmail => email != null && email!.isNotEmpty;
  bool get isEmailVerified => hasEmail && emailVerifiedAt != null;

  factory User.fromJson(Map<String, dynamic> json) => User(
    id: json['id'] as String,
    username: json['username'] as String,
    displayName: json['displayName'] as String,
    avatarRev: (json['avatarRev'] as num).toInt(),
    localSyncKey: json['localSyncKey'] as String,
    email: json['email'] as String?,
    emailVerifiedAt: (json['emailVerifiedAt'] as num?)?.toInt(),
    createdAt: (json['createdAt'] as num).toInt(),
  );
}

class DeviceInfo {
  const DeviceInfo({
    required this.id,
    required this.name,
    required this.platform,
    required this.lastSeen,
  });

  final String id;
  final String name;
  final String platform;
  final int lastSeen;

  factory DeviceInfo.fromJson(Map<String, dynamic> json) => DeviceInfo(
    id: json['id'] as String,
    name: json['name'] as String,
    platform: json['platform'] as String,
    lastSeen: (json['lastSeen'] as num).toInt(),
  );
}

class Tokens {
  const Tokens({
    required this.accessToken,
    required this.accessExpiresAt,
    required this.refreshToken,
    required this.refreshExpiresAt,
  });

  final String accessToken;
  final int accessExpiresAt;
  final String refreshToken;
  final int refreshExpiresAt;

  Map<String, dynamic> toJson() => {
    'accessToken': accessToken,
    'accessExpiresAt': accessExpiresAt,
    'refreshToken': refreshToken,
    'refreshExpiresAt': refreshExpiresAt,
  };

  factory Tokens.fromJson(Map<String, dynamic> json) => Tokens(
    accessToken: json['accessToken'] as String,
    accessExpiresAt: (json['accessExpiresAt'] as num).toInt(),
    refreshToken: json['refreshToken'] as String,
    refreshExpiresAt: (json['refreshExpiresAt'] as num).toInt(),
  );
}

class AuthSession {
  const AuthSession({
    required this.tokens,
    required this.user,
    required this.device,
  });

  final Tokens tokens;
  final User user;
  final DeviceInfo device;

  factory AuthSession.fromJson(Map<String, dynamic> json) => AuthSession(
    tokens: Tokens.fromJson(json),
    user: User.fromJson(json['user'] as Map<String, dynamic>),
    device: DeviceInfo.fromJson(json['device'] as Map<String, dynamic>),
  );
}

class Device {
  const Device({
    required this.id,
    required this.name,
    required this.platform,
    required this.lanUrls,
    required this.firstSeen,
    required this.lastSeen,
    required this.current,
    required this.apps,
  });

  final String id;
  final String name;
  final String platform;
  final List<String> lanUrls;
  final int firstSeen;
  final int lastSeen;
  final bool current;
  final List<String> apps;

  factory Device.fromJson(Map<String, dynamic> json) => Device(
    id: json['id'] as String,
    name: json['name'] as String,
    platform: json['platform'] as String,
    lanUrls: ((json['lanUrls'] as List<dynamic>?) ?? const [])
        .map((e) => e as String)
        .toList(growable: false),
    firstSeen: (json['firstSeen'] as num).toInt(),
    lastSeen: (json['lastSeen'] as num).toInt(),
    current: json['current'] as bool? ?? false,
    apps: ((json['apps'] as List<dynamic>?) ?? const [])
        .map((e) => e as String)
        .toList(growable: false),
  );
}

class LinkedApp {
  const LinkedApp({
    required this.id,
    required this.name,
    required this.firstAt,
    required this.lastAt,
    required this.deviceIds,
  });

  final String id;
  final String name;
  final int firstAt;
  final int lastAt;
  final List<String> deviceIds;

  factory LinkedApp.fromJson(Map<String, dynamic> json) => LinkedApp(
    id: json['id'] as String,
    name: json['name'] as String,
    firstAt: (json['firstAt'] as num).toInt(),
    lastAt: (json['lastAt'] as num).toInt(),
    deviceIds: ((json['deviceIds'] as List<dynamic>?) ?? const [])
        .map((e) => e as String)
        .toList(growable: false),
  );
}

class PairCode {
  const PairCode({
    required this.code,
    required this.secret,
    required this.expiresAt,
  });

  final String code;
  final String secret;
  final int expiresAt;

  factory PairCode.fromJson(Map<String, dynamic> json) => PairCode(
    code: json['code'] as String,
    secret: json['secret'] as String,
    expiresAt: (json['expiresAt'] as num).toInt(),
  );
}

class LoginRequestCreated {
  const LoginRequestCreated({
    required this.requestId,
    required this.pollToken,
    required this.approveToken,
    required this.userCode,
    required this.expiresAt,
    required this.intervalSeconds,
  });

  final String requestId;
  final String pollToken;
  final String approveToken;
  final String userCode;
  final int expiresAt;
  final int intervalSeconds;

  String get approveQrUri => 'letthub://approve?t=$approveToken';

  factory LoginRequestCreated.fromJson(Map<String, dynamic> json) =>
      LoginRequestCreated(
        requestId: json['requestId'] as String,
        pollToken: json['pollToken'] as String,
        approveToken: json['approveToken'] as String,
        userCode: json['userCode'] as String,
        expiresAt: (json['expiresAt'] as num).toInt(),
        intervalSeconds: (json['interval'] as num).toInt(),
      );
}

class LoginApproveInfo {
  const LoginApproveInfo({
    required this.app,
    required this.appName,
    required this.deviceName,
    required this.platform,
    required this.userCode,
    required this.ip,
    required this.createdAt,
  });

  final String app;
  final String appName;
  final String deviceName;
  final String platform;
  final String userCode;
  final String ip;
  final int createdAt;

  factory LoginApproveInfo.fromJson(Map<String, dynamic> json) =>
      LoginApproveInfo(
        app: json['app'] as String,
        appName: json['appName'] as String,
        deviceName: json['deviceName'] as String,
        platform: json['platform'] as String,
        userCode: json['userCode'] as String,
        ip: json['ip'] as String,
        createdAt: (json['createdAt'] as num).toInt(),
      );
}

class LoginPollResult {
  const LoginPollResult({required this.pending, this.session});

  final bool pending;
  final AuthSession? session;
}

class DocInfo {
  const DocInfo({
    required this.name,
    required this.version,
    required this.size,
    required this.updatedAt,
  });

  final String name;
  final int version;
  final int size;
  final int updatedAt;

  factory DocInfo.fromJson(Map<String, dynamic> json) => DocInfo(
    name: json['name'] as String,
    version: (json['version'] as num).toInt(),
    size: (json['size'] as num).toInt(),
    updatedAt: (json['updatedAt'] as num).toInt(),
  );
}

class DocPayload {
  const DocPayload({
    required this.version,
    required this.updatedAt,
    required this.doc,
  });

  final int version;
  final int updatedAt;
  final dynamic doc;

  factory DocPayload.fromJson(Map<String, dynamic> json) => DocPayload(
    version: (json['version'] as num).toInt(),
    updatedAt: (json['updatedAt'] as num).toInt(),
    doc: json['doc'],
  );
}

class DocFetchResult {
  const DocFetchResult({required this.notModified, this.doc});

  final bool notModified;
  final DocPayload? doc;
}

class HistoryEntry {
  const HistoryEntry({
    required this.version,
    required this.size,
    required this.updatedAt,
    required this.deleted,
    this.deviceId,
  });

  final int version;
  final int size;
  final int updatedAt;
  final String? deviceId;
  final bool deleted;

  factory HistoryEntry.fromJson(Map<String, dynamic> json) => HistoryEntry(
    version: (json['version'] as num).toInt(),
    size: (json['size'] as num).toInt(),
    updatedAt: (json['updatedAt'] as num).toInt(),
    deviceId: json['deviceId'] as String?,
    deleted: json['deleted'] as bool? ?? false,
  );
}

class KVInfo {
  const KVInfo({
    required this.key,
    required this.version,
    required this.size,
    required this.updatedAt,
  });

  final String key;
  final int version;
  final int size;
  final int updatedAt;

  factory KVInfo.fromJson(Map<String, dynamic> json) => KVInfo(
    key: json['key'] as String,
    version: (json['version'] as num).toInt(),
    size: (json['size'] as num).toInt(),
    updatedAt: (json['updatedAt'] as num).toInt(),
  );
}

class KVPage {
  const KVPage({required this.items, this.next});

  final List<KVInfo> items;
  final String? next;

  factory KVPage.fromJson(Map<String, dynamic> json) => KVPage(
    items: ((json['items'] as List<dynamic>?) ?? const [])
        .map((e) => KVInfo.fromJson(e as Map<String, dynamic>))
        .toList(growable: false),
    next: json['next'] as String?,
  );
}

class KVPayload {
  const KVPayload({
    required this.version,
    required this.updatedAt,
    required this.value,
  });

  final int version;
  final int updatedAt;
  final dynamic value;

  factory KVPayload.fromJson(Map<String, dynamic> json) => KVPayload(
    version: (json['version'] as num).toInt(),
    updatedAt: (json['updatedAt'] as num).toInt(),
    value: json['value'],
  );
}

class AuditEvent {
  const AuditEvent({
    required this.id,
    required this.at,
    required this.event,
    required this.ip,
    required this.userAgent,
    this.deviceId,
    this.appId,
    this.detail,
  });

  final int id;
  final int at;
  final String event;
  final String ip;
  final String userAgent;
  final String? deviceId;
  final String? appId;
  final dynamic detail;

  factory AuditEvent.fromJson(Map<String, dynamic> json) => AuditEvent(
    id: (json['id'] as num).toInt(),
    at: (json['at'] as num).toInt(),
    event: json['event'] as String,
    ip: json['ip'] as String? ?? '',
    userAgent: json['userAgent'] as String? ?? '',
    deviceId: json['deviceId'] as String?,
    appId: json['appId'] as String?,
    detail: json['detail'],
  );
}

class AuditPage {
  const AuditPage({required this.events, this.nextBefore, this.nextBeforeId});

  final List<AuditEvent> events;
  final int? nextBefore;
  final int? nextBeforeId;

  factory AuditPage.fromJson(Map<String, dynamic> json) => AuditPage(
    events: ((json['events'] as List<dynamic>?) ?? const [])
        .map((e) => AuditEvent.fromJson(e as Map<String, dynamic>))
        .toList(growable: false),
    nextBefore: (json['nextBefore'] as num?)?.toInt(),
    nextBeforeId: (json['nextBeforeId'] as num?)?.toInt(),
  );
}

class OAuthTokenResponse {
  const OAuthTokenResponse({
    required this.accessToken,
    required this.tokenType,
    required this.expiresIn,
    required this.refreshToken,
    required this.scope,
  });

  final String accessToken;
  final String tokenType;
  final int expiresIn;
  final String refreshToken;
  final String scope;

  factory OAuthTokenResponse.fromJson(Map<String, dynamic> json) =>
      OAuthTokenResponse(
        accessToken: json['access_token'] as String,
        tokenType: json['token_type'] as String,
        expiresIn: (json['expires_in'] as num).toInt(),
        refreshToken: json['refresh_token'] as String,
        scope: json['scope'] as String? ?? '',
      );
}
