import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:test/test.dart';

void main() {
  const fixedNowMs = 1_700_000_000_000;

  http.Response jsonResp(
    Object? body, [
    int status = 200,
    Map<String, String>? headers,
  ]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
  );

  Tokens makeTokens({
    String access = 'lh_at_initial_secret_token_12345',
    String refresh = 'lh_rt_initial_secret_token_67890',
    int accessExpiresAt = fixedNowMs + 15 * 60 * 1000,
    int refreshExpiresAt = fixedNowMs + 60 * 24 * 3600 * 1000,
  }) => Tokens(
    accessToken: access,
    accessExpiresAt: accessExpiresAt,
    refreshToken: refresh,
    refreshExpiresAt: refreshExpiresAt,
  );

  Map<String, dynamic> userJson({int avatarRev = 0}) => {
    'id': 'u1',
    'username': 'alice',
    'displayName': 'Alice',
    'avatarRev': avatarRev,
    'localSyncKey': 'sync1',
    'email': 'alice@example.com',
    'emailVerifiedAt': fixedNowMs,
    'createdAt': fixedNowMs,
  };

  group('LettHubClient token lifecycle & security', () {
    test('rejects invalid appId at construction', () {
      expect(
        () => LettHubClient(appId: '../bad', storage: MemorySessionStorage()),
        throwsArgumentError,
      );
    });

    test(
      'single-flight refresh coalesces concurrent requests when token expires',
      () async {
        final storage = MemorySessionStorage(
          initialTokens: makeTokens(accessExpiresAt: fixedNowMs + 1000),
          initialDeviceId: '0123456789abcdef0123456789abcdef',
        );

        var refreshCount = 0;
        var meCount = 0;

        final mock = MockClient((req) async {
          if (req.url.path == '/api/auth/token') {
            refreshCount++;
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            expect(body['grantType'], 'refresh_token');
            expect(body['refreshToken'], 'lh_rt_initial_secret_token_67890');
            return jsonResp(
              makeTokens(
                access: 'lh_at_rotated_token_999',
                refresh: 'lh_rt_rotated_token_999',
              ).toJson(),
            );
          }
          if (req.url.path == '/api/me') {
            meCount++;
            expect(
              req.headers['Authorization'],
              'Bearer lh_at_rotated_token_999',
            );
            return jsonResp(userJson());
          }
          return jsonResp({'error': 'not_found'}, 404);
        });

        final client = LettHubClient(
          appId: 'lettlist',
          storage: storage,
          httpClient: mock,
          now: () => DateTime.fromMillisecondsSinceEpoch(fixedNowMs),
          deviceMetadata: const DeviceMetadata(name: 'Test', platform: 'test'),
        );
        await client.init();

        final results = await Future.wait(
          List.generate(5, (_) => client.getMe()),
        );
        expect(results.length, 5);
        expect(refreshCount, 1);
        expect(meCount, 5);
        expect(client.currentTokens?.accessToken, 'lh_at_rotated_token_999');
        expect(
          (await storage.readTokens())?.refreshToken,
          'lh_rt_rotated_token_999',
        );
      },
    );

    test(
      '401 invalid_grant on refresh clears storage and triggers onSessionExpired',
      () async {
        final storage = MemorySessionStorage(
          initialTokens: makeTokens(accessExpiresAt: fixedNowMs - 100),
          initialDeviceId: '0123456789abcdef0123456789abcdef',
        );
        var expiredCalled = 0;

        final mock = MockClient((req) async {
          if (req.url.path == '/api/auth/token') {
            return jsonResp({'error': 'invalid_grant'}, 401);
          }
          return jsonResp({'error': 'unauthorized'}, 401);
        });

        final client = LettHubClient(
          appId: 'lettudio',
          storage: storage,
          httpClient: mock,
          now: () => DateTime.fromMillisecondsSinceEpoch(fixedNowMs),
          deviceMetadata: const DeviceMetadata(name: 'Test', platform: 'test'),
          onSessionExpired: () => expiredCalled++,
        );
        await client.init();

        await expectLater(
          client.getMe(),
          throwsA(
            isA<ApiException>()
                .having((e) => e.statusCode, 'statusCode', 401)
                .having((e) => e.code, 'code', 'invalid_grant'),
          ),
        );
        expect(expiredCalled, 1);
        expect(client.currentTokens, isNull);
        expect(await storage.readTokens(), isNull);
      },
    );

    test(
      'handles 429 rate limit, 409 conflict version, gzip syncDoc, and never leaks secrets',
      () async {
        final storage = MemorySessionStorage(
          initialTokens: makeTokens(accessExpiresAt: fixedNowMs + 600_000),
          initialDeviceId: '0123456789abcdef0123456789abcdef',
        );
        var docGetCalls = 0;
        var docPutCalls = 0;

        final mock = MockClient((req) async {
          if (req.url.path == '/api/auth/login') {
            return jsonResp(
              {'error': 'rate_limited'},
              429,
              {'retry-after': '42'},
            );
          }
          if (req.method == 'GET' &&
              req.url.path == '/api/data/lettudio/docs/playlists') {
            docGetCalls++;
            if (docGetCalls == 1) {
              return jsonResp({
                'version': 1,
                'updatedAt': fixedNowMs,
                'doc': {
                  'items': ['a'],
                },
              });
            }
            return jsonResp({
              'version': 2,
              'updatedAt': fixedNowMs,
              'doc': {
                'items': ['a', 'b'],
              },
            });
          }
          if (req.method == 'PUT' &&
              req.url.path == '/api/data/lettudio/docs/playlists') {
            docPutCalls++;
            expect(req.headers['Content-Encoding'], 'gzip');
            final decoded =
                jsonDecode(utf8.decode(gzip.decode(req.bodyBytes)))
                    as Map<String, dynamic>;
            if (docPutCalls == 1) {
              expect(req.headers['If-Match'], '"1"');
              return jsonResp({'error': 'conflict', 'version': 2}, 409);
            }
            expect(req.headers['If-Match'], '"2"');
            expect(decoded['doc']['items'], ['a', 'b', 'c']);
            return jsonResp({'version': 3});
          }
          if (req.url.path == '/oauth/token') {
            expect(
              req.headers['Content-Type'],
              'application/x-www-form-urlencoded',
            );
            return jsonResp({
              'access_token': 'lh_at_oauth',
              'token_type': 'Bearer',
              'expires_in': 900,
              'refresh_token': 'lh_rt_oauth',
              'scope': 'profile',
            });
          }
          return jsonResp({'error': 'forbidden'}, 403);
        });

        final client = LettHubClient(
          appId: 'lettudio',
          storage: storage,
          httpClient: mock,
          now: () => DateTime.fromMillisecondsSinceEpoch(fixedNowMs),
          deviceMetadata: const DeviceMetadata(name: 'Test', platform: 'test'),
        );
        await client.init();

        try {
          await client.login(
            username: 'alice',
            password: 'SuperSecretPassword!',
          );
          fail('expected ApiException');
        } on ApiException catch (e) {
          expect(e.statusCode, 429);
          expect(e.retryAfterSeconds, 42);
          expect(e.toString(), isNot(contains('SuperSecretPassword')));
        }

        final synced = await client.syncDoc(
          name: 'playlists',
          gzipBody: true,
          merge: (remote) {
            final items = List<String>.from(
              (remote?.doc as Map<String, dynamic>?)?['items'] as List? ?? [],
            );
            items.add('c');
            return {'items': items};
          },
        );
        expect(synced.version, 3);
        expect(docGetCalls, 2);
        expect(docPutCalls, 2);

        final oauth = await client.exchangeAuthorizationCode(
          code: 'lh_ac_test',
          redirectUri: 'https://hub.lettcups.top/app/callback',
          codeVerifier: 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk',
        );
        expect(oauth.accessToken, 'lh_at_oauth');

        await expectLater(
          client.putAvatar(Uint8List.fromList([1, 2, 3])),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'invalid_image'),
          ),
        );
      },
    );
  });

  group('LettHubClient loopback HTTP integration', () {
    test('handles login-requests polling and doc restore over TCP', () async {
      var pollCount = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        await utf8.decoder.bind(req).join();
        if (req.method == 'POST' && req.uri.path == '/api/login-requests') {
          req.response
            ..statusCode = 201
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'requestId': 'req1',
                'pollToken': 'lh_lp_123',
                'approveToken': 'lh_la_1234567890abcdef',
                'userCode': 'ABCD2345',
                'expiresAt': fixedNowMs + 600_000,
                'interval': 2,
              }),
            );
        } else if (req.method == 'POST' &&
            req.uri.path == '/api/login-requests/poll') {
          pollCount++;
          if (pollCount == 1) {
            req.response
              ..statusCode = 202
              ..headers.contentType = ContentType.json
              ..write('{"status":"pending"}');
          } else {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'accessToken': 'lh_at_approved',
                  'accessExpiresAt':
                      DateTime.now().millisecondsSinceEpoch + 900_000,
                  'refreshToken': 'lh_rt_approved',
                  'refreshExpiresAt':
                      DateTime.now().millisecondsSinceEpoch + 3600_000,
                  'user': userJson(),
                  'device': {
                    'id': 'dev1',
                    'name': 'Test',
                    'platform': 'test',
                    'lastSeen': fixedNowMs,
                  },
                }),
              );
          }
        } else if (req.method == 'POST' &&
            req.uri.path == '/api/data/lettlist/docs/items/restore') {
          expect(req.headers.value('authorization'), 'Bearer lh_at_approved');
          expect(req.headers.value('if-match'), '"4"');
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"version":5}');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final client = LettHubClient(
        appId: 'lettlist',
        storage: MemorySessionStorage(
          initialServerUrl: 'http://127.0.0.1:${server.port}',
        ),
        deviceMetadata: const DeviceMetadata(name: 'Test', platform: 'test'),
      );
      addTearDown(client.close);
      await client.init();

      final created = await client.createLoginRequest();
      expect(created.userCode, 'ABCD2345');

      final p1 = await client.pollLoginRequest(
        requestId: created.requestId,
        pollToken: created.pollToken,
      );
      expect(p1.pending, isTrue);

      final p2 = await client.pollLoginRequest(
        requestId: created.requestId,
        pollToken: created.pollToken,
      );
      expect(p2.pending, isFalse);
      expect(p2.session?.user.username, 'alice');

      final v = await client.restoreDoc(
        name: 'items',
        targetVersion: 2,
        currentVersion: 4,
      );
      expect(v, 5);
    });
  });

  group('exchangeLegacyToken', () {
    test(
      'posts the legacy token without Bearer and stores new tokens',
      () async {
        final storage = MemorySessionStorage(
          initialDeviceId: '0123456789abcdef0123456789abcdef',
        );
        late Map<String, dynamic> sent;
        final mock = MockClient((req) async {
          expect(req.method, 'POST');
          expect(req.url.path, '/api/auth/legacy-exchange');
          expect(req.headers.containsKey('Authorization'), isFalse);
          sent = jsonDecode(req.body) as Map<String, dynamic>;
          if (sent['legacyToken'] != 'a' * 64) {
            return jsonResp({'error': 'invalid_grant'}, 401);
          }
          return jsonResp({
            'accessToken': 'lh_at_exchanged_access_token_1',
            'accessExpiresAt': fixedNowMs + 900000,
            'refreshToken': 'lh_rt_exchanged_refresh_token_1',
            'refreshExpiresAt': fixedNowMs + 86400000,
            'user': userJson(),
            'device': {
              'id': 'd1',
              'name': 'Test',
              'platform': 'test',
              'lastSeen': fixedNowMs,
            },
          });
        });
        final client = LettHubClient(
          appId: 'lettcups',
          storage: storage,
          httpClient: mock,
          now: () => DateTime.fromMillisecondsSinceEpoch(fixedNowMs),
          deviceMetadata: const DeviceMetadata(name: 'Test', platform: 'test'),
        );
        addTearDown(client.close);
        await client.init();

        final session = await client.exchangeLegacyToken(legacyToken: 'a' * 64);
        expect(sent['app'], 'lettcups');
        expect(sent['device']['id'], '0123456789abcdef0123456789abcdef');
        expect(session.user.username, 'alice');
        expect(
          client.currentTokens?.accessToken,
          'lh_at_exchanged_access_token_1',
        );
        expect(
          (await storage.readTokens())?.refreshToken,
          'lh_rt_exchanged_refresh_token_1',
        );

        await expectLater(
          client.exchangeLegacyToken(legacyToken: 'b' * 64),
          throwsA(
            isA<ApiException>()
                .having((e) => e.statusCode, 'statusCode', 401)
                .having((e) => e.code, 'code', 'invalid_grant'),
          ),
        );
      },
    );
  });
}
