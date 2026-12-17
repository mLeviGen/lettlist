import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:lettlist/letthub_sheet.dart';
import 'package:lettlist/library.dart';
import 'package:lettlist/local_images.dart';
import 'package:lettlist/main.dart';
import 'package:lettlist/profile_section.dart';
import 'package:lettlist/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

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
  final samplePng = Uint8List.fromList([
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x08,
    0x06,
    0x00,
    0x00,
    0x00,
    0x1F,
    0x15,
    0xC4,
    0x89,
    0x00,
    0x00,
    0x00,
    0x0A,
    0x49,
    0x44,
    0x41,
    0x54,
    0x78,
    0x9C,
    0x63,
    0x00,
    0x01,
    0x00,
    0x00,
    0x05,
    0x00,
    0x01,
    0x0D,
    0x0A,
    0x2D,
    0xB4,
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4E,
    0x44,
    0xAE,
    0x42,
    0x60,
    0x82,
  ]);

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

  testWidgets(
    'LettHub account UI supports login, devices, pair code, and logout',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('lettlist-hub-ui-');
      final storage = MemorySessionStorage();

      var devices = [
        {
          'id': 'd1',
          'name': 'Мой Pixel',
          'platform': 'android',
          'lanUrls': <String>[],
          'firstSeen': 1_700_000_000_000,
          'lastSeen': 1_700_000_000_000,
          'current': true,
          'apps': ['lettlist'],
        },
        {
          'id': 'd2',
          'name': 'Рабочий ПК',
          'platform': 'windows',
          'lanUrls': <String>[],
          'firstSeen': 1_700_000_000_000,
          'lastSeen': 1_700_000_100_000,
          'current': false,
          'apps': ['lettlist'],
        },
        {
          'id': 'd3',
          'name': 'Старый планшет',
          'platform': 'android',
          'lanUrls': <String>[],
          'firstSeen': 1_600_000_000_000,
          'lastSeen': 1_600_000_000_000,
          'current': false,
          'apps': ['lettlist'],
        },
      ];
      final deletedDevices = <String>[];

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
          return _jsonResp({'error': 'not_found'}, 404);
        }
        if (req.method == 'PUT' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          return _jsonResp({'version': 1});
        }
        if (req.method == 'GET' && req.url.path == '/api/devices') {
          return _jsonResp(devices);
        }
        if (req.method == 'DELETE' &&
            req.url.path.startsWith('/api/devices/')) {
          final id = req.url.path.substring('/api/devices/'.length);
          if (id == 'd3') {
            return _jsonResp({'error': 'forbidden'}, 403);
          }
          deletedDevices.add(id);
          devices = devices.where((d) => d['id'] != id).toList();
          return http.Response('', 204);
        }
        if (req.method == 'POST' && req.url.path == '/api/pair/code') {
          return _jsonResp({
            'code': '482917',
            'secret': 'AbCdEfGhIjKlMnOpQrStUv',
            'expiresAt': DateTime.now().millisecondsSinceEpoch + 300_000,
          });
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
      // Первая синхронизация стартует через 1,5 с после запуска.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ещё'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Войти через LettID'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Логин и пароль'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Логин'), 'alice');
      await tester.enterText(
        find.widgetWithText(TextField, 'Пароль'),
        'StrongPassword123',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Войти').last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      expect(find.text('Алиса'), findsOneWidget);
      expect(find.text('@alice'), findsOneWidget);
      expect(find.text('Онлайн'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('Управлять аккаунтом'), findsOneWidget);

      // Inspect Connection + Pair QR offer.
      await tester.tap(find.text('Подключение'));
      await tester.pumpAndSettle();
      expect(find.text('https://hub.lettcups.top'), findsOneWidget);
      await tester.tap(find.text('Подключить устройство'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('482 917'), findsOneWidget);
      await tester.tap(find.byTooltip('Закрыть').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Закрыть').last);
      await tester.pumpAndSettle();

      // Inspect Devices modal, delete a device, and verify 403 handling on clean-inactive.
      await tester.tap(find.text('Устройства'));
      await tester.pumpAndSettle();
      expect(find.text('Это устройство'), findsOneWidget);
      expect(find.text('Рабочий ПК'), findsOneWidget);
      expect(find.text('Старый планшет'), findsOneWidget);
      expect(find.text('Убрать неактивные'), findsOneWidget);

      await tester.tap(find.byTooltip('Убрать').first);
      await tester.pumpAndSettle();
      expect(deletedDevices, ['d2']);
      expect(find.text('Рабочий ПК'), findsNothing);

      // Single remaining inactive device still triggers delete icon -> 403 shows clear toast.
      await tester.tap(find.byTooltip('Убрать').first);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);

      // Logout with confirmation.
      await tester.tap(find.text('Выйти'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Выйти').last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(FilledButton, 'Войти через LettID'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox());
      lib.dispose();
      dir.deleteSync(recursive: true);
    },
  );

  test(
    'fetches, caches on disk, validates, and clears LettID profile avatar',
    () async {
      final dir = Directory.systemTemp.createTempSync('lettlist-avatar-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/library.json');
      final storage = MemorySessionStorage();

      var serverAvatarRev = 1;
      var serverAvatarBytes = samplePng;
      var avatarCalls = 0;
      String? lastIfNoneMatch;

      MockClient buildMock() => MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/api/auth/login') {
          return _jsonResp({
            'accessToken': 'lh_at_av',
            'accessExpiresAt': DateTime.now().millisecondsSinceEpoch + 900_000,
            'refreshToken': 'lh_rt_av',
            'refreshExpiresAt':
                DateTime.now().millisecondsSinceEpoch + 3600_000,
            'user': {
              'id': 'u1',
              'username': 'alice',
              'displayName': 'Алиса',
              'avatarRev': serverAvatarRev,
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
        if (req.method == 'GET' && req.url.path == '/api/me') {
          return _jsonResp({
            'id': 'u1',
            'username': 'alice',
            'displayName': 'Алиса',
            'avatarRev': serverAvatarRev,
            'localSyncKey': 'sync1',
            'createdAt': 1_700_000_000_000,
          });
        }
        if (req.method == 'GET' && req.url.path == '/api/me/avatar') {
          avatarCalls++;
          lastIfNoneMatch = req.headers['If-None-Match'];
          if (serverAvatarRev <= 0) {
            return _jsonResp({'error': 'not_found'}, 404);
          }
          if (lastIfNoneMatch == '"$serverAvatarRev"') {
            return http.Response('', 304);
          }
          return http.Response.bytes(
            serverAvatarBytes,
            200,
            headers: {
              'content-type': 'image/png',
              'etag': '"$serverAvatarRev"',
            },
          );
        }
        if (req.method == 'GET' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          return _jsonResp({
            'version': 1,
            'updatedAt': 1,
            'doc': {'records': {}},
          });
        }
        if (req.method == 'PUT' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          return _jsonResp({'version': 2});
        }
        if (req.method == 'POST' && req.url.path == '/api/auth/logout') {
          return http.Response('', 204);
        }
        return _jsonResp({'error': 'not_found'}, 404);
      });

      final lib = MobileLibrary(
        file,
        hubStorage: storage,
        hubHttpClient: buildMock(),
      );
      await lib.load();
      await lib.loginLettHub(
        username: 'alice',
        password: 'StrongPassword123',
        serverUrl: 'https://hub.lettcups.top',
      );
      expect(avatarCalls, 1);
      expect(lib.profileAvatarRev, 1);
      expect(lib.profileAvatarBytes, samplePng);
      final cacheFile = File('${dir.path}/cache/avatar.bin');
      expect(cacheFile.existsSync(), isTrue);

      // Sync again at same rev should skip /api/me/avatar.
      await lib.sync();
      expect(avatarCalls, 1);

      // Reload restores cached avatar offline without fetching.
      await lib.flush();
      lib.dispose();
      final reloaded = MobileLibrary(
        file,
        hubStorage: storage,
        hubHttpClient: buildMock(),
      );
      await reloaded.load();
      expect(reloaded.profileAvatarRev, 1);
      expect(reloaded.profileAvatarBytes, samplePng);

      // Reject non-image spoofed payload and keep previous valid avatar.
      serverAvatarRev = 2;
      serverAvatarBytes = Uint8List.fromList(utf8.encode('<svg/>'));
      await reloaded.sync();
      expect(lastIfNoneMatch, '"1"');
      expect(reloaded.profileAvatarRev, 1);
      expect(reloaded.profileAvatarBytes, samplePng);

      // Rev 0 removes avatar from memory and disk cache.
      serverAvatarRev = 0;
      await reloaded.sync();
      expect(reloaded.profileAvatarBytes, isNull);
      expect(reloaded.profileAvatarRev, 0);
      expect(cacheFile.existsSync(), isFalse);
      reloaded.dispose();
    },
  );

  testWidgets(
    'LettID profile avatar renders on More, Profile, and LettHub screens',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('lettlist-avatar-ui-');
      final storage = MemorySessionStorage(
        initialTokens: Tokens(
          accessToken: 'lh_at_av_ui',
          accessExpiresAt: DateTime.now().millisecondsSinceEpoch + 900_000,
          refreshToken: 'lh_rt_av_ui',
          refreshExpiresAt: DateTime.now().millisecondsSinceEpoch + 3600_000,
        ),
        initialServerUrl: 'https://hub.lettcups.top',
      );

      final mock = MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/api/me') {
          return _jsonResp({
            'id': 'u1',
            'username': 'alice',
            'displayName': 'Алиса',
            'avatarRev': 1,
            'localSyncKey': 'sync1',
            'createdAt': 1_700_000_000_000,
          });
        }
        if (req.method == 'GET' && req.url.path == '/api/me/avatar') {
          return http.Response.bytes(
            samplePng,
            200,
            headers: const {'content-type': 'image/png', 'etag': '"1"'},
          );
        }
        if (req.method == 'GET' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          return _jsonResp({
            'version': 1,
            'updatedAt': 1,
            'doc': {'records': {}},
          });
        }
        if (req.method == 'PUT' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          return _jsonResp({'version': 2});
        }
        if (req.method == 'GET' && req.url.path == '/api/devices') {
          return _jsonResp(const []);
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
      // Первая синхронизация стартует через 1,5 с после запуска.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ещё'));
      await tester.pumpAndSettle();
      final moreAvatars = tester
          .widgetList<CircleAvatar>(find.byType(CircleAvatar))
          .where((a) => a.backgroundImage is MemoryImage);
      expect(moreAvatars.length, 1);

      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Сервер'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLettThemeData(themeById(null)),
          home: LettHubPage(library: lib),
        ),
      );
      await tester.pumpAndSettle();
      final hubAvatars = tester
          .widgetList<CircleAvatar>(find.byType(CircleAvatar))
          .where((a) => a.backgroundImage is MemoryImage);
      expect(hubAvatars.length, 1);

      await tester.pumpWidget(const SizedBox());
      lib.dispose();
      dir.deleteSync(recursive: true);
    },
  );

  testWidgets(
    'ProfileSection uploads/deletes avatar and updates displayName & deviceName',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('lettlist-profile-ops-');
      final storage = MemorySessionStorage(
        initialTokens: Tokens(
          accessToken: 'lh_at_ops',
          accessExpiresAt: DateTime.now().millisecondsSinceEpoch + 900_000,
          refreshToken: 'lh_rt_ops',
          refreshExpiresAt: DateTime.now().millisecondsSinceEpoch + 3600_000,
        ),
        initialServerUrl: 'https://hub.lettcups.top',
      );

      var avatarRev = 0;
      var displayName = 'Алиса';
      var deviceName = 'Pixel';
      var putAvatarCalled = false;
      var deleteAvatarCalled = false;
      var patchMeCalled = false;
      var putDeviceCalled = false;

      final mock = MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/api/me') {
          return _jsonResp({
            'id': 'u1',
            'username': 'alice',
            'displayName': displayName,
            'avatarRev': avatarRev,
            'localSyncKey': 'sync1',
            'createdAt': 1_700_000_000_000,
          });
        }
        if (req.method == 'PATCH' && req.url.path == '/api/me') {
          patchMeCalled = true;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          displayName = body['displayName'] as String;
          return _jsonResp({
            'id': 'u1',
            'username': 'alice',
            'displayName': displayName,
            'avatarRev': avatarRev,
            'localSyncKey': 'sync1',
            'createdAt': 1_700_000_000_000,
          });
        }
        if (req.method == 'PUT' && req.url.path == '/api/me/avatar') {
          putAvatarCalled = true;
          expect(
            req.headers['Content-Type'] ?? req.headers['content-type'],
            'image/png',
          );
          avatarRev = 3;
          return _jsonResp({'avatarRev': 3});
        }
        if (req.method == 'DELETE' && req.url.path == '/api/me/avatar') {
          deleteAvatarCalled = true;
          avatarRev = 0;
          return http.Response('', 204);
        }
        if (req.method == 'GET' && req.url.path == '/api/me/avatar') {
          if (avatarRev == 0) return _jsonResp({'error': 'not_found'}, 404);
          return http.Response.bytes(
            samplePng,
            200,
            headers: {'content-type': 'image/png', 'etag': '"$avatarRev"'},
          );
        }
        if (req.method == 'GET' && req.url.path == '/api/devices') {
          return _jsonResp([
            {
              'id': 'd1',
              'name': deviceName,
              'platform': 'android',
              'lanUrls': [],
              'firstSeen': 1_700_000_000_000,
              'lastSeen': 1_700_000_000_000,
              'current': true,
              'apps': ['lettlist'],
            },
          ]);
        }
        if (req.method == 'PUT' && req.url.path == '/api/devices/current') {
          putDeviceCalled = true;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          deviceName = body['name'] as String;
          return _jsonResp({
            'id': 'd1',
            'name': deviceName,
            'platform': 'android',
            'lanUrls': [],
            'firstSeen': 1_700_000_000_000,
            'lastSeen': 1_700_000_000_000,
            'current': true,
            'apps': ['lettlist'],
          });
        }
        if (req.method == 'GET' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          return _jsonResp({
            'version': 1,
            'updatedAt': 1,
            'doc': {'records': {}},
          });
        }
        if (req.method == 'PUT' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          return _jsonResp({'version': 2});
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
      await lib.sync();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLettThemeData(themeById('silver')),
          home: ProfilePage(
            library: lib,
            onOpenBridge: () {},
            onPickAvatar: () async => samplePng,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open edit menu -> upload avatar.
      await tester.tap(find.byTooltip('Изменить'));
      await tester.pumpAndSettle();
      expect(find.text('Удалить аватар'), findsNothing);
      await tester.tap(find.text('Изменить аватар'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      expect(putAvatarCalled, isTrue);
      expect(lib.profileAvatarRev, 3);
      expect(find.byType(Image), findsOneWidget);

      // Edit menu now offers Delete avatar -> remove it.
      await tester.tap(find.byTooltip('Изменить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить аватар'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(deleteAvatarCalled, isTrue);
      expect(lib.profileAvatarBytes, isNull);

      // Edit profile & device names.
      await tester.tap(find.byTooltip('Изменить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Изменить имя'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Отображаемое имя'),
        'Алиса Новая',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Имя этого устройства'),
        'Pixel 9',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      expect(patchMeCalled, isTrue);
      expect(putDeviceCalled, isTrue);
      expect(find.text('Алиса Новая'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      lib.dispose();
      dir.deleteSync(recursive: true);
    },
  );

  group('Local image sync over LettHub', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    Uint8List build2x2Bmp() {
      // 2x2 24-bit uncompressed BMP: 14-byte file header + 40-byte DIB header + 16-byte pixel data = 70 bytes.
      return Uint8List.fromList([
        // BITMAPFILEHEADER (14 bytes)
        0x42, 0x4D, // 'BM'
        70, 0, 0, 0, // bfSize = 70
        0, 0, 0, 0, // bfReserved1, bfReserved2
        54, 0, 0, 0, // bfOffBits = 54
        // BITMAPINFOHEADER (40 bytes)
        40, 0, 0, 0, // biSize = 40
        2, 0, 0, 0, // biWidth = 2
        2, 0, 0, 0, // biHeight = 2
        1, 0, // biPlanes = 1
        24, 0, // biBitCount = 24
        0, 0, 0, 0, // biCompression = BI_RGB (0)
        16, 0, 0, 0, // biSizeImage = 16
        0x13, 0x0B, 0, 0, // biXPelsPerMeter
        0x13, 0x0B, 0, 0, // biYPelsPerMeter
        0, 0, 0, 0, // biClrUsed
        0, 0, 0, 0, // biClrImportant
        // Pixel data: 2 rows * (2 * 3 bytes + 2 padding bytes) = 16 bytes
        0xFF, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00,
        0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00,
      ]);
    }

    Map<String, dynamic> decodeRequestBody(http.Request req) {
      final encoding =
          req.headers['Content-Encoding'] ?? req.headers['content-encoding'];
      final raw = encoding == 'gzip'
          ? utf8.decode(gzip.decode(req.bodyBytes))
          : req.body;
      return jsonDecode(raw) as Map<String, dynamic>;
    }

    test(
      'banner sync PC -> Mobile including BMP compression & 304 Not Modified',
      () async {
        final dirA = Directory.systemTemp.createTempSync('lettlist-img-pc-');
        final dirB = Directory.systemTemp.createTempSync('lettlist-img-mob-');
        addTearDown(() {
          if (dirA.existsSync()) dirA.deleteSync(recursive: true);
          if (dirB.existsSync()) dirB.deleteSync(recursive: true);
        });

        final remoteDocs =
            <String, ({int version, int updatedAt, Map<String, dynamic> doc})>{};
        var libraryVersion = 0;
        var sawLibraryNotModified = false;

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
              'accessToken': 'lh_at_img_test',
              'accessExpiresAt':
                  DateTime.now().millisecondsSinceEpoch + 900_000,
              'refreshToken': 'lh_rt_img_test',
              'refreshExpiresAt':
                  DateTime.now().millisecondsSinceEpoch + 3_600_000,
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
                'platform': 'windows',
                'lastSeen': 1_700_000_000_000,
              },
            });
          }
          if (req.method == 'GET' && req.url.path == '/api/devices') {
            return _jsonResp(<Object>[]);
          }
          if (req.method == 'GET' &&
              req.url.path == '/api/data/lettlist/docs') {
            return _jsonResp({
              'docs': [
                for (final e in remoteDocs.entries)
                  {
                    'name': e.key,
                    'version': e.value.version,
                    'size': jsonEncode(e.value.doc).length,
                    'updatedAt': e.value.updatedAt,
                  },
              ],
            });
          }
          const docsPrefix = '/api/data/lettlist/docs/';
          if (req.url.path.startsWith(docsPrefix)) {
            final name = Uri.decodeComponent(
              req.url.path.substring(docsPrefix.length),
            );
            if (req.method == 'GET') {
              final existing = remoteDocs[name];
              if (name == 'library' &&
                  existing != null &&
                  existing.version > 0 &&
                  req.headers['If-None-Match'] == '"${existing.version}"') {
                sawLibraryNotModified = true;
                return http.Response('', 304);
              }
              if (existing == null) {
                return _jsonResp({'error': 'not_found'}, 404);
              }
              return _jsonResp({
                'version': existing.version,
                'updatedAt': existing.updatedAt,
                'doc': existing.doc,
              });
            }
            if (req.method == 'PUT') {
              final payload = decodeRequestBody(req);
              final existing = remoteDocs[name];
              final expectedMatch = existing == null
                  ? '"0"'
                  : '"${existing.version}"';
              if (req.headers['If-Match'] != expectedMatch) {
                return _jsonResp({
                  'error': 'conflict',
                  'version': existing?.version ?? 0,
                }, 409);
              }
              final nextVersion = (existing?.version ?? 0) + 1;
              remoteDocs[name] = (
                version: nextVersion,
                updatedAt: DateTime.now().millisecondsSinceEpoch,
                doc: (payload['doc'] as Map).cast<String, dynamic>(),
              );
              if (name == 'library') {
                libraryVersion = nextVersion;
              }
              return _jsonResp({'version': nextVersion});
            }
            if (req.method == 'DELETE') {
              final existing = remoteDocs[name];
              if (existing == null) {
                return _jsonResp({'error': 'not_found'}, 404);
              }
              if (req.headers['If-Match'] != '"${existing.version}"') {
                return _jsonResp({
                  'error': 'conflict',
                  'version': existing.version,
                }, 409);
              }
              remoteDocs.remove(name);
              return http.Response('', 204);
            }
          }
          return _jsonResp({'error': 'not_found'}, 404);
        });

        // Part 1: PC saves BMP (converted to PNG locally) + legacy BMP on disk and uploads.
        LocalImageStore.configure(dirA);
        final libA = MobileLibrary(
          File('${dirA.path}/library.json'),
          hubStorage: MemorySessionStorage(),
          hubHttpClient: mock,
          persist: false,
        );
        await libA.load();

        final bmpBytes = build2x2Bmp();
        final savedUri = await LocalImageStore.saveBytes(
          bmpBytes,
          bucket: 'banners',
        );
        expect(savedUri, isNotNull);
        expect(savedUri, startsWith('local://banners/'));
        expect(savedUri, endsWith('.png'));

        const legacyBmpUri = 'local://banners/107a592c2b8e2aaf.bmp';
        final legacyFile = File(
          '${dirA.path}/banners/107a592c2b8e2aaf.bmp',
        );
        legacyFile.parent.createSync(recursive: true);
        legacyFile.writeAsBytesSync(bmpBytes);

        libA.putTask({
          'Id': 't_bmp',
          'Name': 'Banner Task',
          'Done': false,
          'Due': 0,
          'FocusMinutes': 25,
          'CoverUrl': legacyBmpUri,
        });

        await libA.loginLettHub(
          username: 'alice',
          password: 'StrongPassword123',
          serverUrl: 'https://hub.lettcups.top',
        );
        expect(libraryVersion, 1);

        final remoteImg = remoteDocs['img.banners.107a592c2b8e2aaf.bmp'];
        expect(remoteImg, isNotNull);
        final encodedData = remoteImg!.doc['data'] as String?;
        expect(encodedData, isNotNull);
        expect(encodedData, isNotEmpty);
        final uploadedBytes = base64Decode(encodedData!);
        expect(LocalImageStore.detectExtension(uploadedBytes), 'png');

        // Part 2: Mobile downloads banner on login, then re-downloads even on 304 Not Modified.
        final libB = MobileLibrary(
          File('${dirB.path}/library.json'),
          hubStorage: MemorySessionStorage(),
          hubHttpClient: mock,
          persist: false,
        );
        await libB.load();

        final changesBeforeDownload = LocalImageStore.changes.value;
        await libB.loginLettHub(
          username: 'alice',
          password: 'StrongPassword123',
          serverUrl: 'https://hub.lettcups.top',
        );
        final downloadedFile = LocalImageStore.resolveExisting(
          legacyBmpUri,
          root: dirB,
        );
        expect(downloadedFile, isNotNull);
        expect(
          LocalImageStore.changes.value,
          greaterThan(changesBeforeDownload),
        );

        // Delete local file on Mobile and sync again -> library returns 304, banner still re-downloads.
        downloadedFile!.deleteSync();
        expect(
          LocalImageStore.resolveExisting(legacyBmpUri, root: dirB),
          isNull,
        );
        final changesBefore304 = LocalImageStore.changes.value;
        await libB.sync();
        expect(sawLibraryNotModified, isTrue);
        expect(
          LocalImageStore.resolveExisting(legacyBmpUri, root: dirB),
          isNotNull,
        );
        expect(LocalImageStore.changes.value, greaterThan(changesBefore304));

        libB.dispose();
        libA.dispose();
      },
    );

    test('banner quota 413 does not break main library sync', () async {
      final dir = Directory.systemTemp.createTempSync('lettlist-img-413-');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      const bannerUri = 'local://banners/1111222233334444.png';
      final bannerFile = File('${dir.path}/banners/1111222233334444.png');
      bannerFile.parent.createSync(recursive: true);
      bannerFile.writeAsBytesSync(samplePng);

      var imgPutAttempted = false;
      var libraryUploaded = false;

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
            'accessToken': 'lh_at_413_test',
            'accessExpiresAt': DateTime.now().millisecondsSinceEpoch + 900_000,
            'refreshToken': 'lh_rt_413_test',
            'refreshExpiresAt':
                DateTime.now().millisecondsSinceEpoch + 3_600_000,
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
        if (req.method == 'GET' && req.url.path == '/api/devices') {
          return _jsonResp(<Object>[]);
        }
        if (req.method == 'GET' && req.url.path == '/api/data/lettlist/docs') {
          return _jsonResp({'docs': <Object>[]});
        }
        if (req.method == 'GET' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          return _jsonResp({'error': 'not_found'}, 404);
        }
        if (req.method == 'PUT' &&
            req.url.path == '/api/data/lettlist/docs/library') {
          libraryUploaded = true;
          return _jsonResp({'version': 1});
        }
        if (req.method == 'PUT' &&
            req.url.path.startsWith('/api/data/lettlist/docs/img.banners.')) {
          imgPutAttempted = true;
          return _jsonResp({'error': 'quota_exceeded'}, 413);
        }
        return _jsonResp({'error': 'not_found'}, 404);
      });

      final lib = MobileLibrary(
        File('${dir.path}/library.json'),
        hubStorage: MemorySessionStorage(),
        hubHttpClient: mock,
        persist: false,
      );
      await lib.load();
      lib.putTask({
        'Id': 't_quota',
        'Name': 'Quota Task',
        'Done': false,
        'Due': 0,
        'FocusMinutes': 25,
        'CoverUrl': bannerUri,
      });

      await lib.loginLettHub(
        username: 'alice',
        password: 'StrongPassword123',
        serverUrl: 'https://hub.lettcups.top',
      );

      expect(imgPutAttempted, isTrue);
      expect(libraryUploaded, isTrue);
      expect(lib.online, isTrue);
      expect(lib.syncError, isNull);
      lib.dispose();
    });

    test(
      'safe orphan GC deletes only old unreferenced img.* docs (> 10 min)',
      () async {
        final dir = Directory.systemTemp.createTempSync('lettlist-img-gc-');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        const activeUri = 'local://banners/5555666677778888.png';
        const activeDoc = 'img.banners.5555666677778888.png';
        const oldOrphanDoc = 'img.banners.aaaa1111bbbb2222.png';
        const recentOrphanDoc = 'img.banners.cccc3333dddd4444.png';

        final activeFile = File('${dir.path}/banners/5555666677778888.png');
        activeFile.parent.createSync(recursive: true);
        activeFile.writeAsBytesSync(samplePng);

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final deletedDocs = <String>[];
        var remoteLibrary = <String, dynamic>{'records': <String, String>{}};
        var libraryVersion = 1;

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
              'accessToken': 'lh_at_gc_test',
              'accessExpiresAt':
                  DateTime.now().millisecondsSinceEpoch + 900_000,
              'refreshToken': 'lh_rt_gc_test',
              'refreshExpiresAt':
                  DateTime.now().millisecondsSinceEpoch + 3_600_000,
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
          if (req.method == 'GET' && req.url.path == '/api/devices') {
            return _jsonResp(<Object>[]);
          }
          if (req.method == 'GET' &&
              req.url.path == '/api/data/lettlist/docs') {
            return _jsonResp({
              'docs': [
                {
                  'name': activeDoc,
                  'version': 1,
                  'size': 256,
                  'updatedAt': nowMs - 60 * 1000,
                },
                {
                  'name': oldOrphanDoc,
                  'version': 1,
                  'size': 256,
                  'updatedAt': nowMs - 30 * 60 * 1000,
                },
                {
                  'name': recentOrphanDoc,
                  'version': 1,
                  'size': 256,
                  'updatedAt': nowMs - 60 * 1000,
                },
                {
                  'name': 'library',
                  'version': libraryVersion,
                  'size': 512,
                  'updatedAt': nowMs - 60 * 60 * 1000,
                },
              ],
            });
          }
          if (req.method == 'GET' &&
              req.url.path == '/api/data/lettlist/docs/library') {
            return _jsonResp({
              'version': libraryVersion,
              'updatedAt': nowMs,
              'doc': remoteLibrary,
            });
          }
          if (req.method == 'PUT' &&
              req.url.path == '/api/data/lettlist/docs/library') {
            final payload = decodeRequestBody(req);
            remoteLibrary = (payload['doc'] as Map).cast<String, dynamic>();
            libraryVersion++;
            return _jsonResp({'version': libraryVersion});
          }
          const docsPrefix = '/api/data/lettlist/docs/';
          if (req.method == 'DELETE' && req.url.path.startsWith(docsPrefix)) {
            final name = Uri.decodeComponent(
              req.url.path.substring(docsPrefix.length),
            );
            deletedDocs.add(name);
            return http.Response('', 204);
          }
          return _jsonResp({'error': 'not_found'}, 404);
        });

        final lib = MobileLibrary(
          File('${dir.path}/library.json'),
          hubStorage: MemorySessionStorage(),
          hubHttpClient: mock,
          persist: false,
        );
        await lib.load();
        lib.putTask({
          'Id': 't_active',
          'Name': 'Active Task',
          'Done': false,
          'Due': 0,
          'FocusMinutes': 25,
          'CoverUrl': activeUri,
        });

        await lib.loginLettHub(
          username: 'alice',
          password: 'StrongPassword123',
          serverUrl: 'https://hub.lettcups.top',
        );

        expect(deletedDocs, [oldOrphanDoc]);
        expect(deletedDocs, isNot(contains(recentOrphanDoc)));
        expect(deletedDocs, isNot(contains('library')));
        expect(deletedDocs, isNot(contains(activeDoc)));
        lib.dispose();
      },
    );

    test(
      'active queue covers sync ahead of archive cover throttle',
      () async {
        final dirA = Directory.systemTemp.createTempSync('lettlist-prio-a-');
        final dirB = Directory.systemTemp.createTempSync('lettlist-prio-b-');
        addTearDown(() {
          if (dirA.existsSync()) dirA.deleteSync(recursive: true);
          if (dirB.existsSync()) dirB.deleteSync(recursive: true);
        });

        final remoteDocs =
            <String, ({int version, int updatedAt, Map<String, dynamic> doc})>{};
        final uploadedDocs = <String>[];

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
              'accessToken': 'lh_at_prio_test',
              'accessExpiresAt':
                  DateTime.now().millisecondsSinceEpoch + 900_000,
              'refreshToken': 'lh_rt_prio_test',
              'refreshExpiresAt':
                  DateTime.now().millisecondsSinceEpoch + 3_600_000,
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
                'platform': 'windows',
                'lastSeen': 1_700_000_000_000,
              },
            });
          }
          if (req.method == 'GET' && req.url.path == '/api/devices') {
            return _jsonResp(<Object>[]);
          }
          if (req.method == 'GET' &&
              req.url.path == '/api/data/lettlist/docs') {
            return _jsonResp({
              'docs': [
                for (final e in remoteDocs.entries)
                  {
                    'name': e.key,
                    'version': e.value.version,
                    'size': jsonEncode(e.value.doc).length,
                    'updatedAt': e.value.updatedAt,
                  },
              ],
            });
          }
          const docsPrefix = '/api/data/lettlist/docs/';
          if (req.url.path.startsWith(docsPrefix)) {
            final name = Uri.decodeComponent(
              req.url.path.substring(docsPrefix.length),
            );
            if (req.method == 'GET') {
              final existing = remoteDocs[name];
              if (existing == null) {
                return _jsonResp({'error': 'not_found'}, 404);
              }
              return _jsonResp({
                'version': existing.version,
                'updatedAt': existing.updatedAt,
                'doc': existing.doc,
              });
            }
            if (req.method == 'PUT') {
              final payload = decodeRequestBody(req);
              final existing = remoteDocs[name];
              final expectedMatch = existing == null
                  ? '"0"'
                  : '"${existing.version}"';
              if (req.headers['If-Match'] != expectedMatch) {
                return _jsonResp({
                  'error': 'conflict',
                  'version': existing?.version ?? 0,
                }, 409);
              }
              final nextVersion = (existing?.version ?? 0) + 1;
              remoteDocs[name] = (
                version: nextVersion,
                updatedAt: DateTime.now().millisecondsSinceEpoch,
                doc: (payload['doc'] as Map).cast<String, dynamic>(),
              );
              uploadedDocs.add(name);
              return _jsonResp({'version': nextVersion});
            }
            if (req.method == 'DELETE') {
              final existing = remoteDocs[name];
              if (existing == null) {
                return _jsonResp({'error': 'not_found'}, 404);
              }
              if (req.headers['If-Match'] != '"${existing.version}"') {
                return _jsonResp({
                  'error': 'conflict',
                  'version': existing.version,
                }, 409);
              }
              remoteDocs.remove(name);
              return http.Response('', 204);
            }
          }
          return _jsonResp({'error': 'not_found'}, 404);
        });

        LocalImageStore.configure(dirA);
        final libA = MobileLibrary(
          File('${dirA.path}/library.json'),
          hubStorage: MemorySessionStorage(),
          hubHttpClient: mock,
          persist: false,
        );
        await libA.load();

        final archiveUris = <String>[];
        for (var i = 0; i < 30; i++) {
          final hex = i.toRadixString(16).padLeft(16, '0');
          final uri = 'local://covers/$hex.png';
          archiveUris.add(uri);
          final coverFile = File('${dirA.path}/covers/$hex.png');
          coverFile.parent.createSync(recursive: true);
          coverFile.writeAsBytesSync(samplePng);
          final id = 'done-${i.toString().padLeft(2, '0')}';
          libA.putTitleWithStatus({
            ...newTitle('Archive $i'),
            'Id': id,
            'Poster': uri,
          }, 'done');
        }

        const activeHex = 'ffff000011112222';
        const activeUri = 'local://covers/$activeHex.png';
        const activeDocName = 'img.covers.$activeHex.png';
        final activeFile = File('${dirA.path}/covers/$activeHex.png');
        activeFile.parent.createSync(recursive: true);
        activeFile.writeAsBytesSync(samplePng);
        libA.putTitleWithStatus({
          ...newTitle('Active Watch'),
          'Id': 'watch-1',
          'Poster': activeUri,
        }, 'watching');

        await libA.loginLettHub(
          username: 'alice',
          password: 'StrongPassword123',
          serverUrl: 'https://hub.lettcups.top',
        );

        expect(remoteDocs.containsKey(activeDocName), isTrue);
        final uploadedArchiveDocs = uploadedDocs
            .where((d) => d.startsWith('img.covers.') && d != activeDocName)
            .toList();
        expect(uploadedArchiveDocs.length, lessThanOrEqualTo(24));
        final remoteCoverDocsCount = remoteDocs.keys
            .where((k) => k.startsWith('img.covers.'))
            .length;
        expect(remoteCoverDocsCount, lessThanOrEqualTo(25));

        // Populate all 30 archive covers with newer timestamps than activeDocName
        // so priority (not timestamp) guarantees activeUri downloads on pass 1.
        final baseNow = DateTime.now().millisecondsSinceEpoch;
        final activeEntry = remoteDocs[activeDocName]!;
        remoteDocs[activeDocName] = (
          version: activeEntry.version,
          updatedAt: baseNow - 60_000,
          doc: activeEntry.doc,
        );
        final encodedSample = base64Encode(samplePng);
        for (var i = 0; i < archiveUris.length; i++) {
          final docName = LocalImageStore.docNameForUri(archiveUris[i])!;
          final existing = remoteDocs[docName];
          remoteDocs[docName] = (
            version: existing?.version ?? 1,
            updatedAt: baseNow + i + 1000,
            doc: existing?.doc ??
                {
                  'v': 1,
                  'uri': archiveUris[i],
                  'mime': 'image/png',
                  'data': encodedSample,
                },
          );
        }

        final libB = MobileLibrary(
          File('${dirB.path}/library.json'),
          hubStorage: MemorySessionStorage(),
          hubHttpClient: mock,
          persist: false,
        );
        await libB.load();
        await libB.loginLettHub(
          username: 'alice',
          password: 'StrongPassword123',
          serverUrl: 'https://hub.lettcups.top',
        );

        expect(
          LocalImageStore.resolveExisting(activeUri, root: dirB),
          isNotNull,
        );
        final downloadedArchiveCount = archiveUris
            .where(
              (u) => LocalImageStore.resolveExisting(u, root: dirB) != null,
            )
            .length;
        expect(downloadedArchiveCount, lessThanOrEqualTo(24));

        libB.dispose();
        libA.dispose();
      },
    );
  });
}
