import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class PkceChallenge {
  PkceChallenge._({required this.verifier, required this.challenge});

  final String verifier;
  final String challenge;
  final String method = 'S256';

  static String computeS256Challenge(String verifier) {
    final digest = sha256.convert(ascii.encode(verifier));
    return base64Url.encode(digest.bytes).replaceAll('=', '');
  }

  factory PkceChallenge.generate({int byteLength = 32, Random? random}) {
    if (byteLength < 32 || byteLength > 96) {
      throw RangeError.range(byteLength, 32, 96, 'byteLength');
    }
    final rng = random ?? Random.secure();
    final bytes = Uint8List(byteLength);
    for (var i = 0; i < byteLength; i++) {
      bytes[i] = rng.nextInt(256);
    }
    final verifier = base64Url.encode(bytes).replaceAll('=', '');
    return PkceChallenge._(
      verifier: verifier,
      challenge: computeS256Challenge(verifier),
    );
  }

  factory PkceChallenge.fromVerifier(String verifier) {
    if (!RegExp(r'^[A-Za-z0-9._~-]{43,128}$').hasMatch(verifier)) {
      throw ArgumentError.value(
        verifier,
        'verifier',
        'Invalid RFC 7636 verifier',
      );
    }
    return PkceChallenge._(
      verifier: verifier,
      challenge: computeS256Challenge(verifier),
    );
  }
}

class OAuthCallbackException implements Exception {
  const OAuthCallbackException(this.code, [this.description]);

  final String code;
  final String? description;

  @override
  String toString() => 'OAuthCallbackException($code)';
}

class OAuthCallbackResult {
  const OAuthCallbackResult({
    required this.code,
    required this.state,
    required this.issuer,
  });

  final String code;
  final String state;
  final String issuer;
}

abstract final class OAuthPkceHelper {
  static String generateState({Random? random}) {
    final rng = random ?? Random.secure();
    final bytes = Uint8List(24);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = rng.nextInt(256);
    }
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static Uri buildAuthorizeUri({
    required String serverUrl,
    required String clientId,
    required String redirectUri,
    required PkceChallenge pkce,
    required String state,
    List<String>? scopes,
  }) {
    final base = Uri.parse(serverUrl.trim().replaceFirst(RegExp(r'/+$'), ''));
    final query = <String, String>{
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'code_challenge': pkce.challenge,
      'code_challenge_method': pkce.method,
      'state': state,
      if (scopes != null && scopes.isNotEmpty) 'scope': scopes.join(' '),
    };
    return base.replace(path: '/oauth/authorize', queryParameters: query);
  }

  static OAuthCallbackResult parseCallbackUri(
    Uri callbackUri, {
    required String expectedState,
    required String expectedIssuer,
  }) {
    final params = callbackUri.queryParametersAll;
    String? single(String key) {
      final list = params[key];
      if (list == null || list.isEmpty) return null;
      if (list.length > 1) {
        throw const OAuthCallbackException(
          'invalid_request',
          'duplicate parameter',
        );
      }
      return list.single;
    }

    final issuer = single('iss');
    final normalizedExpectedIss = expectedIssuer.trim().replaceFirst(
      RegExp(r'/+$'),
      '',
    );
    if (issuer == null || issuer != normalizedExpectedIss) {
      throw const OAuthCallbackException('invalid_issuer');
    }

    final state = single('state');
    if (state == null || state != expectedState) {
      throw const OAuthCallbackException('invalid_state');
    }

    final err = single('error');
    if (err != null && err.isNotEmpty) {
      throw OAuthCallbackException(err);
    }

    final code = single('code');
    if (code == null || code.isEmpty) {
      throw const OAuthCallbackException('missing_code');
    }

    return OAuthCallbackResult(code: code, state: state, issuer: issuer);
  }
}
