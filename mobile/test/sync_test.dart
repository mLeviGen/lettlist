import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';

import '../../bridge/bin/bridge.dart';

void main() {
  test('independent episode marks survive concurrent writes and deletions propagate', () async {
    const key = 'local-test-key-000000000000000000';
    final folder = Directory.systemTemp.createTempSync('lettlist-sync-');
    final bridge = LibraryBridge(folder, key);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(bridge.handle);
    final pc = MobileLibrary(File('${folder.path}/pc.json'));
    final phone = MobileLibrary(File('${folder.path}/phone.json'));
    final outsider = MobileLibrary(File('${folder.path}/outsider.json'));
    final url = 'http://127.0.0.1:${server.port}';
    try {
      final item = newTitle('Two episodes');
      item['Episodes'] = [
        {'Key': 'one', 'Season': 1, 'Number': 1, 'Minutes': 23},
        {'Key': 'two', 'Season': 1, 'Number': 2, 'Minutes': 24},
      ];
      final titleId = item['Id'] as String;
      pc.putTitle(item);
      await pc.configure(url, key);
      await phone.configure(url, key);
      await outsider.configure(url, 'different-key-000000000000000000');
      expect(outsider.syncError, contains('отклонил'));
      expect(outsider.titles, isEmpty);
      expect(phone.titles.single['Name'], 'Two episodes');
      pc.mark(item, pc.episodes(item).first, true);
      phone.mark(item, phone.episodes(item).last, true);
      phone.putTask({
        'Id': 'desk',
        'Name': 'Read',
        'Done': false,
        'Due': 0,
        'FocusMinutes': 25,
      });
      await Future.wait([pc.sync(), phone.sync()]);
      await Future.wait([pc.sync(), phone.sync()]);
      expect(pc.seen(item), 2);
      expect(phone.seen(item), 2);
      expect(pc.history.length, 2);
      expect(pc.tasks.single['Id'], 'desk');
      expect(pc.syncError, isNull);
      expect(phone.syncError, isNull);

      pc.removeTitle(titleId);
      await pc.sync();
      await phone.sync();
      expect(phone.title(titleId), isNull);
      final restarted = LibraryBridge(folder, key);
      await restarted.load();
    } finally {
      await Future.wait([pc.flush(), phone.flush(), outsider.flush()]);
      pc.dispose();
      phone.dispose();
      outsider.dispose();
      await server.close(force: true);
      folder.deleteSync(recursive: true);
    }
  });
}
