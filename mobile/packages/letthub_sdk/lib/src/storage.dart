import 'dart:math';

import 'models.dart';
import 'qr_codec.dart';

String generateClientDeviceId({Random? random}) {
  final rng = random ?? Random.secure();
  final sb = StringBuffer();
  for (var i = 0; i < 16; i++) {
    sb.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

abstract class SessionStorage {
  Future<Tokens?> readTokens();
  Future<void> writeTokens(Tokens tokens);
  Future<void> clearTokens();
  Future<String> readOrCreateDeviceId();
  Future<String> readServerUrl();
  Future<void> writeServerUrl(String url);
}

class MemorySessionStorage implements SessionStorage {
  MemorySessionStorage({
    Tokens? initialTokens,
    String? initialDeviceId,
    String? initialServerUrl,
  }) : _tokens = initialTokens,
       _deviceId = initialDeviceId,
       _serverUrl = initialServerUrl ?? ServerUrlValidator.defaultUrl;

  Tokens? _tokens;
  String? _deviceId;
  String _serverUrl;

  @override
  Future<Tokens?> readTokens() async => _tokens;

  @override
  Future<void> writeTokens(Tokens tokens) async {
    _tokens = tokens;
  }

  @override
  Future<void> clearTokens() async {
    _tokens = null;
  }

  @override
  Future<String> readOrCreateDeviceId() async =>
      _deviceId ??= generateClientDeviceId();

  @override
  Future<String> readServerUrl() async => _serverUrl;

  @override
  Future<void> writeServerUrl(String url) async {
    _serverUrl = url;
  }
}
