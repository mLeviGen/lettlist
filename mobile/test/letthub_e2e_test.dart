import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:lettlist/library.dart';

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
        if (resp.statusCode == 200) return;
      } on Object {
        // Server still booting.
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

  test(
    'two LettList clients sync titles, episode marks, tasks, and profile via real LettHub server',
    skip: (e2eBin == null || e2eBin.isEmpty)
        ? 'Set LETTHUB_E2E_BIN to run real LettHub Go server E2E test'
        : null,
    () async {
      final apiPort = await _pickUnusedPort();
      final metricsPort = await _pickUnusedPort();
      final dir = Directory.systemTemp.createTempSync('lettlist-e2e-');
      final baseUrl = 'http://127.0.0.1:$apiPort';

      final proc = await Process.start(
        e2eBin!,
        const ['serve'],
        environment: {
          'LETTHUB_ADDR': '127.0.0.1:$apiPort',
          'LETTHUB_METRICS_ADDR': '127.0.0.1:$metricsPort',
          'LETTHUB_DATA_DIR': '${dir.path}/hub-data',
          'LETTHUB_PUBLIC_URL': baseUrl,
          'LETTHUB_LOG_LEVEL': 'warn',
          'LETTHUB_HASH_CONCURRENCY': '2',
        },
      );
      addTearDown(() async {
        proc.kill();
        await proc.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => -1,
        );
        dir.deleteSync(recursive: true);
      });

      await _waitForReady(Uri.parse('$baseUrl/ready'));

      final pcStorage = MemorySessionStorage(initialServerUrl: baseUrl);
      final pc = MobileLibrary(
        File('${dir.path}/pc.json'),
        hubStorage: pcStorage,
      );
      final phone = MobileLibrary(
        File('${dir.path}/phone.json'),
        hubStorage: MemorySessionStorage(initialServerUrl: baseUrl),
      );
      try {
        await pc.load();
        await phone.load();

        final title = newTitle('Frieren');
        title['Episodes'] = [
          {'Key': 'ep1', 'Season': 1, 'Number': 1, 'Minutes': 24},
          {'Key': 'ep2', 'Season': 1, 'Number': 2, 'Minutes': 24},
        ];
        final titleId = title['Id'] as String;
        pc.putTitle(title);

        await pc.registerLettHub(
          username: 'lettlist_e2e',
          password: 'StrongPassword#2026',
          displayName: 'E2E User',
          serverUrl: baseUrl,
        );
        final pairing = LettHubClient(appId: 'lettlist', storage: pcStorage);
        addTearDown(pairing.close);
        await pairing.init();
        final offer = await pairing.createPairCode();
        await phone.pairLettHub(
          code: offer.code,
          secret: offer.secret,
          serverUrl: baseUrl,
        );

        expect(phone.titles.single['Name'], 'Frieren');
        expect(phone.profileName, 'E2E User');
        await phone.setProfile('Новое имя', null);
        await phone.sync();
        await pc.sync();
        expect(pc.profileName, 'Новое имя');

        pc.mark(title, pc.episodes(title).first, true);
        phone.mark(title, phone.episodes(title).last, true);
        phone.putTask({
          'Id': 't1',
          'Name': 'Проверить LettHub',
          'CoverUrl': 'https://example.com/lettlist-cover.png',
          'Done': false,
          'Due': 0,
          'FocusMinutes': 20,
        });

        await Future.wait([pc.sync(), phone.sync()]);
        await Future.wait([pc.sync(), phone.sync()]);
        expect(pc.syncError, isNull);
        expect(phone.syncError, isNull);
        expect(pc.seen(title), 2);
        expect(phone.seen(title), 2);
        expect(pc.tasks.single['Name'], 'Проверить LettHub');
        expect(
          pc.tasks.single['CoverUrl'],
          'https://example.com/lettlist-cover.png',
        );

        pc.putTask({...pc.tasks.single}..remove('CoverUrl'));
        await pc.sync();
        await phone.sync();
        expect(phone.tasks.single.containsKey('CoverUrl'), isFalse);

        phone.setTaskDone('t1', true);
        final completedAt = phone.tasks.single['CompletedAt'];
        expect(completedAt, isA<int>());
        await phone.sync();
        await pc.sync();
        expect(pc.tasks.single['CompletedAt'], completedAt);
        pc.setTaskDone('t1', false);
        await pc.sync();
        await phone.sync();
        expect(phone.tasks.single['Done'], isFalse);
        expect(phone.tasks.single.containsKey('CompletedAt'), isFalse);

        pc.removeTitle(titleId);
        await pc.sync();
        await phone.sync();
        expect(phone.title(titleId), isNull);

        await pc.disconnectLettHub();
        await phone.disconnectLettHub();
      } finally {
        await Future.wait([pc.flush(), phone.flush()]);
        pc.dispose();
        phone.dispose();
      }
    },
  );
}
