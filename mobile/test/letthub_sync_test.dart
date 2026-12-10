import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/main.dart';
import 'package:material_ui/material_ui.dart';

http.Response _jsonResp(
  Object? body, [
  int status = 200,
  Map<String, String>? headers,
]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
);

void main() {
  group('MobileLibrary LettHub unit & security', () {
    test('login uses app=lettlist, stores tokens out of library.json, syncs with gzip/ETag/409', () async {
      final dir = Directory.systemTemp.createTempSync('lettlist-hub-unit-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/library.json');
      final storage = MemorySessionStorage();

      var docVersion = 0;
      Map<String, String> remoteRecords = {};
      var simulatedConcurrentBump = false;
      var sawGzipPut = false;
      var sawNotModified = false;

      final mock = MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/api/me') {
          return _jsonResp({
            'id': 'u1',
            'username': 'alice',
            'displayName': 'Алиса',
            'avatarRev': 0,
            'localSyncKey': 'sync1',
            'createdAt': 1_700_000_000_000,
          });
        }
        if (req.method == 'POST' && req.url.path == '/api/auth/login') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['app'], 'lettlist');
          return _jsonResp({
            'accessToken': 'lh_at_secret_test',
            'accessExpiresAt': DateTime.now().millisecondsSinceEpoch + 900_000,
            'refreshToken': 'lh_rt_secret_test',
            'refreshExpiresAt':
                DateTime.now().millisecondsSinceEpoch + 3600_000,
            'user': {
              'id': 'u1',
              'username': 'alice',
              'displayName': 'Алиса',
              'avatarRev': 0,
              'localSyncKey': 'sync1',
              'createdAt': 1_700_000_000_000,
            },
            'device': {
              'id': 'd1',
              'name': 'LettList',
              'platform': 'android',
              'lastSeen': 1_700_000_000_000,
            },
          });
        }
        if (req.method == 'GET' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          if (req.headers['If-None-Match'] == '"$docVersion"' &&
              docVersion > 0) {
            sawNotModified = true;
            return http.Response('', 304);
          }
          if (docVersion == 0) {
            return _jsonResp({'error': 'not_found'}, 404);
          }
          return _jsonResp({
            'version': docVersion,
            'updatedAt': 1_700_000_000_000,
            'doc': {'records': remoteRecords},
          });
        }
        if (req.method == 'PUT' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          expect(req.headers['Content-Encoding'], 'gzip');
          sawGzipPut = true;
          final payload = jsonDecode(
            utf8.decode(gzip.decode(req.bodyBytes)),
          ) as Map<String, dynamic>;
          if (docVersion == 1 && !simulatedConcurrentBump) {
            simulatedConcurrentBump = true;
            docVersion = 2;
            remoteRecords = {
              ...remoteRecords,
              'task/remote_t': pack({
                'Id': 'remote_t',
                'Name': 'От соседа',
                'Done': false,
                'Due': 0,
                'FocusMinutes': 15,
              }),
            };
            return _jsonResp({'error': 'conflict', 'version': 2}, 409);
          }
          expect(req.headers['If-Match'], '"$docVersion"');
          docVersion++;
          remoteRecords = (payload['doc']['records'] as Map)
              .cast<String, String>();
          return _jsonResp({'version': docVersion});
        }
        if (req.method == 'POST' && req.url.path == '/api/auth/logout') {
          return http.Response('', 204);
        }
        return _jsonResp({'error': 'not_found'}, 404);
      });

      final lib = MobileLibrary(file, hubStorage: storage, hubHttpClient: mock);
      await lib.load();
      final t = newTitle('Магическая битва');
      lib.putTitle(t);

      await lib.loginLettHub(
        username: 'alice',
        password: 'StrongPassword123',
        serverUrl: 'https://hub.lettcups.top',
      );
      expect(lib.hubConnected, isTrue);
      expect(lib.online, isTrue);
      expect(lib.activeTransport, 'LettHub');
      expect(lib.profileName, 'Алиса');
      expect(lib.profileHandle, 'alice');
      expect(sawGzipPut, isTrue);
      expect(docVersion, 1);

      // Tokens must NEVER be written into library.json!
      await lib.flush();
      final savedText = file.readAsStringSync();
      expect(savedText, isNot(contains('lh_at_secret_test')));
      expect(savedText, isNot(contains('lh_rt_secret_test')));
      expect((await storage.readTokens())?.accessToken, 'lh_at_secret_test');

      // 304 Not Modified on idle sync.
      await lib.sync();
      expect(sawNotModified, isTrue);

      // Concurrent 409 conflict merges local task with remote task.
      lib.putTask({
        'Id': 'local_t',
        'Name': 'Локальная',
        'Done': false,
        'Due': 0,
        'FocusMinutes': 25,
      });
      await lib.sync();
      expect(docVersion, 3);
      expect(lib.tasks.length, 2);

      // Logout keeps local library intact.
      await lib.disconnectLettHub();
      expect(lib.hubConnected, isFalse);
      expect(lib.titles.length, 1);
      expect(lib.tasks.length, 2);
      lib.dispose();
    });

    test(
      '401 invalid_grant on refresh clears session but preserves local titles',
      () async {
        final dir = Directory.systemTemp.createTempSync('lettlist-hub-sec-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final file = File('${dir.path}/library.json');
        final storage = MemorySessionStorage(
          initialTokens: const Tokens(
            accessToken: 'lh_at_expired',
            accessExpiresAt: 1,
            refreshToken: 'lh_rt_revoked',
            refreshExpiresAt: 2,
          ),
          initialServerUrl: 'https://hub.lettcups.top',
        );

        final mock = MockClient((req) async {
          if (req.url.path == '/api/auth/token') {
            return _jsonResp({'error': 'invalid_grant'}, 401);
          }
          return _jsonResp({'error': 'unauthorized'}, 401);
        });

        final lib = MobileLibrary(
          file,
          hubStorage: storage,
          hubHttpClient: mock,
        );
        await lib.load();
        lib.putTitle(newTitle('Local Keepsake'));
        expect(lib.hubConnected, isTrue);

        await lib.sync();
        expect(lib.hubConnected, isFalse);
        expect(await storage.readTokens(), isNull);
        expect(lib.syncError, isNotNull);
        expect(lib.titles.single['Name'], 'Local Keepsake');
        lib.dispose();
      },
    );
  });

  testWidgets('LettHub account UI allows sign in and logout from Profile', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('lettlist-hub-ui-');
    final storage = MemorySessionStorage();

    final mock = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/me') {
        return _jsonResp({
          'id': 'u1',
          'username': 'alice',
          'displayName': 'Алиса',
          'avatarRev': 0,
          'localSyncKey': 'sync1',
          'createdAt': 1_700_000_000_000,
        });
      }
      if (req.method == 'POST' && req.url.path == '/api/auth/login') {
        return _jsonResp({
          'accessToken': 'lh_at_ui',
          'accessExpiresAt': DateTime.now().millisecondsSinceEpoch + 900_000,
          'refreshToken': 'lh_rt_ui',
          'refreshExpiresAt': DateTime.now().millisecondsSinceEpoch + 3600_000,
          'user': {
            'id': 'u1',
            'username': 'alice',
            'displayName': 'Алиса',
            'avatarRev': 0,
            'localSyncKey': 'sync1',
            'createdAt': 1_700_000_000_000,
          },
          'device': {
            'id': 'd1',
            'name': 'LettList',
            'platform': 'android',
            'lastSeen': 1_700_000_000_000,
          },
        });
      }
      if (req.method == 'GET' &&
          req.url.path == '/api/data/lettlist/docs/library') {
        return _jsonResp({'error': 'not_found'}, 404);
      }
      if (req.method == 'PUT' &&
          req.url.path == '/api/data/lettlist/docs/library') {
        return _jsonResp({'version': 1});
      }
      if (req.method == 'GET' && req.url.path == '/api/devices') {
        return _jsonResp([
          {
            'id': 'd1',
            'name': 'LettList',
            'platform': 'android',
            'lanUrls': [],
            'firstSeen': 1_700_000_000_000,
            'lastSeen': 1_700_000_000_000,
            'current': true,
            'apps': ['lettlist'],
          },
        ]);
      }
      if (req.method == 'POST' && req.url.path == '/api/auth/logout') {
        return http.Response('', 204);
      }
      return _jsonResp({'error': 'not_found'}, 404);
    });

    final lib = MobileLibrary(
      File('${dir.path}/library.json'),
      hubStorage: storage,
      hubHttpClient: mock,
      persist: false,
    );
    await tester.runAsync(lib.load);

    await tester.pumpWidget(LettListApp(library: lib));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Профиль'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Аккаунт LettID'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Имя пользователя'),
      'alice',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Пароль'),
      'StrongPassword123',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Войти через LettID'));
    await tester.pumpAndSettle();

    expect(find.text('@alice'), findsOneWidget);
    expect(find.text('Онлайн'), findsOneWidget);

    await tester.tap(find.text('Выйти из LettHub'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FilledButton, 'Войти через LettID'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    lib.dispose();
    dir.deleteSync(recursive: true);
  });
}
