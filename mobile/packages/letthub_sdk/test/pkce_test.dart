import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:test/test.dart';

void main() {
  group('PkceChallenge', () {
    test('matches RFC 7636 Appendix B S256 test vector', () {
      const rfcVerifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
      const expectedChallenge = 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM';

      final pkce = PkceChallenge.fromVerifier(rfcVerifier);
      expect(pkce.verifier, rfcVerifier);
      expect(pkce.challenge, expectedChallenge);
      expect(pkce.method, 'S256');
    });

    test('generates valid verifier and challenge lengths without padding', () {
      final pkce = PkceChallenge.generate();
      expect(pkce.verifier.length, inInclusiveRange(43, 128));
      expect(pkce.challenge.contains('='), isFalse);
      expect(pkce.verifier.contains('='), isFalse);
      expect(PkceChallenge.computeS256Challenge(pkce.verifier), pkce.challenge);
    });
  });

  group('OAuthPkceHelper', () {
    test('builds authorize URI and validates matching callback', () {
      final pkce = PkceChallenge.fromVerifier(
        'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk',
      );
      final url = OAuthPkceHelper.buildAuthorizeUri(
        serverUrl: 'https://hub.lettcups.top/',
        clientId: 'letthub',
        redirectUri: 'https://hub.lettcups.top/app/callback',
        pkce: pkce,
        state: 'state_123',
        scopes: ['profile', 'account'],
      );
      expect(url.path, '/oauth/authorize');
      expect(url.queryParameters['response_type'], 'code');
      expect(url.queryParameters['client_id'], 'letthub');
      expect(url.queryParameters['code_challenge_method'], 'S256');
      expect(url.queryParameters['code_challenge'], pkce.challenge);
      expect(url.queryParameters['state'], 'state_123');
      expect(url.queryParameters['scope'], 'profile account');

      final result = OAuthPkceHelper.parseCallbackUri(
        Uri.parse(
          'https://hub.lettcups.top/app/callback?code=lh_ac_abc&state=state_123&iss=https%3A%2F%2Fhub.lettcups.top',
        ),
        expectedState: 'state_123',
        expectedIssuer: 'https://hub.lettcups.top/',
      );
      expect(result.code, 'lh_ac_abc');
      expect(result.state, 'state_123');
      expect(result.issuer, 'https://hub.lettcups.top');
    });

    test('rejects mismatched state, mismatched issuer, or error callbacks', () {
      expect(
        () => OAuthPkceHelper.parseCallbackUri(
          Uri.parse(
            'https://app.example/cb?code=c&state=wrong&iss=https://hub.lettcups.top',
          ),
          expectedState: 'good',
          expectedIssuer: 'https://hub.lettcups.top',
        ),
        throwsA(
          isA<OAuthCallbackException>().having(
            (e) => e.code,
            'code',
            'invalid_state',
          ),
        ),
      );
      expect(
        () => OAuthPkceHelper.parseCallbackUri(
          Uri.parse(
            'https://app.example/cb?code=c&state=good&iss=https://evil.example',
          ),
          expectedState: 'good',
          expectedIssuer: 'https://hub.lettcups.top',
        ),
        throwsA(
          isA<OAuthCallbackException>().having(
            (e) => e.code,
            'code',
            'invalid_issuer',
          ),
        ),
      );
      expect(
        () => OAuthPkceHelper.parseCallbackUri(
          Uri.parse(
            'https://app.example/cb?error=access_denied&state=good&iss=https://hub.lettcups.top',
          ),
          expectedState: 'good',
          expectedIssuer: 'https://hub.lettcups.top',
        ),
        throwsA(
          isA<OAuthCallbackException>().having(
            (e) => e.code,
            'code',
            'access_denied',
          ),
        ),
      );
    });
  });
}
