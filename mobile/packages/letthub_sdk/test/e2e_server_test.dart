import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:test/test.dart';

Future<int> _pickUnusedPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _waitForReady(Uri readyUri) async {
  final client = http.Client();
  try {
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final resp = await client
            .get(readyUri)
            .timeout(const Duration(seconds: 1));
        if (resp.statusCode == 200) {
          return;
        }
      } on Object {
        // Server is still booting.
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('Timed out waiting for $readyUri');
  } finally {
    client.close();
  }
}

void main() {
  final e2eBin = Platform.environment['LETTHUB_E2E_BIN'];
  final skipReason = (e2eBin == null || e2eBin.isEmpty)
      ? 'Set LETTHUB_E2E_BIN to run real Go server E2E tests'
      : null;

  test(
    'SDK end-to-end against real LettHub Go server',
    skip: skipReason,
    () async {
      final apiPort = await _pickUnusedPort();
      final metricsPort = await _pickUnusedPort();
      final dataDir = await Directory.systemTemp.createTemp('letthub_e2e_');
      final baseUrl = 'http://127.0.0.1:$apiPort';

      final process = await Process.start(
        e2eBin!,
        const ['serve'],
        environment: {
          'LETTHUB_ADDR': '127.0.0.1:$apiPort',
          'LETTHUB_METRICS_ADDR': '127.0.0.1:$metricsPort',
          'LETTHUB_DATA_DIR': dataDir.path,
          'LETTHUB_PUBLIC_URL': baseUrl,
          'LETTHUB_LOG_LEVEL': 'warn',
          'LETTHUB_HASH_CONCURRENCY': '2',
        },
      );
      addTearDown(() async {
        process.kill();
        await process.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => -1,
        );
        await dataDir.delete(recursive: true);
      });

      await _waitForReady(Uri.parse('$baseUrl/ready'));

      final lettudio = LettHubClient(
        appId: 'lettudio',
        storage: MemorySessionStorage(initialServerUrl: baseUrl),
        deviceMetadata: const DeviceMetadata(
          name: 'Lettudio Desktop',
          platform: 'windows',
        ),
      );
      addTearDown(lettudio.close);
      await lettudio.init();

      final session = await lettudio.register(
        username: 'e2e_alice',
        password: 'VeryStrongPassword#2026',
        displayName: 'E2E Alice',
      );
      expect(session.user.username, 'e2e_alice');
      final me = await lettudio.getMe();
      expect(me.displayName, 'E2E Alice');

      // 1. Document creation, optimistic concurrency conflict retry via syncDoc + gzip, history & restore.
      final v1 = await lettudio.putDoc(
        name: 'playlists',
        doc: {
          'items': ['track1'],
        },
        ifMatchVersion: 0,
      );
      expect(v1, 1);

      var injectedConflict = false;
      final synced = await lettudio.syncDoc(
        name: 'playlists',
        gzipBody: true,
        merge: (remote) async {
          if (!injectedConflict) {
            injectedConflict = true;
            // Concurrent writer bumps v1 -> v2 before merge commits.
            await lettudio.putDoc(
              name: 'playlists',
              doc: {
                'items': ['track1', 'track2'],
              },
              ifMatchVersion: 1,
            );
          }
          final items = List<String>.from(
            (remote?.doc as Map<String, dynamic>?)?['items'] as List? ?? [],
          );
          items.add('track3');
          return {'items': items};
        },
      );
      expect(synced.version, 3);
      expect(synced.doc['items'], ['track1', 'track2', 'track3']);

      final history = await lettudio.getDocHistory('playlists');
      expect(history.length, greaterThanOrEqualTo(3));
      final restoredVer = await lettudio.restoreDoc(
        name: 'playlists',
        targetVersion: 1,
        currentVersion: 3,
      );
      expect(restoredVer, 4);

      // 2. App isolation: lettudio token cannot access lettlist namespace.
      await expectLater(
        lettudio.listDocs(targetAppId: 'lettlist'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 403)),
      );

      // 3. Pairing flow -> second device joins as letthub (with data_admin).
      final pair = await lettudio.createPairCode();
      expect(pair.code.length, 6);
      expect(pair.secret, isNotEmpty);

      final hubClient = LettHubClient(
        appId: 'letthub',
        storage: MemorySessionStorage(initialServerUrl: baseUrl),
        deviceMetadata: const DeviceMetadata(
          name: 'LettHub Mobile',
          platform: 'android',
        ),
      );
      addTearDown(hubClient.close);
      await hubClient.init();

      await hubClient.redeemPair(code: pair.code, secret: pair.secret);
      final adminRead = await hubClient.getDoc(
        'playlists',
        targetAppId: 'lettudio',
      );
      expect(adminRead.version, 4);
      expect(adminRead.doc['items'], ['track1']);

      // 4. Device login-request flow: new lettlist device waits, phone approves.
      final lettlist = LettHubClient(
        appId: 'lettlist',
        storage: MemorySessionStorage(initialServerUrl: baseUrl),
        deviceMetadata: const DeviceMetadata(
          name: 'LettList Android',
          platform: 'android',
        ),
      );
      addTearDown(lettlist.close);
      await lettlist.init();

      final loginReq = await lettlist.createLoginRequest();
      final pendingPoll = await lettlist.pollLoginRequest(
        requestId: loginReq.requestId,
        pollToken: loginReq.pollToken,
      );
      expect(pendingPoll.pending, isTrue);

      final parsedToken = ApproveQrPayload.parse(loginReq.approveQrUri);
      expect(parsedToken, loginReq.approveToken);

      final info = await hubClient.getLoginApproveInfo(parsedToken!);
      expect(info.app, 'lettlist');
      expect(info.userCode, loginReq.userCode);

      await hubClient.decideLoginRequest(
        approveToken: parsedToken,
        approve: true,
      );

      final approvedPoll = await lettlist.pollLoginRequest(
        requestId: loginReq.requestId,
        pollToken: loginReq.pollToken,
      );
      expect(approvedPoll.pending, isFalse);
      expect(approvedPoll.session?.user.username, 'e2e_alice');
      expect((await lettlist.getMe()).username, 'e2e_alice');

      // 5. Logout revokes token.
      await lettlist.logout();
      expect(lettlist.currentTokens, isNull);
    },
  );
}
