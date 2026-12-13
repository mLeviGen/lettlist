import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';

import '../../bridge/bin/bridge.dart';

void main() {
  test('late catalogue episodes survive simultaneous local edits and show synced marks', () async {
    final folder = Directory.systemTemp.createTempSync(
      'lettlist-watchparts-marks-',
    );
    Fields title(int released, {String? notes}) => {
      ...newTitle('Новинка'),
      'Id': 't1',
      'Notes': notes,
      'Episodes': [
        {'Key': 'catalog-1', 'Season': 1, 'Number': 1, 'Minutes': 23},
      ],
      'WatchParts': [
        {
          'Season': 1,
          'Released': released,
          'Total': 12,
          'Required': true,
          'Minutes': 23,
        },
      ],
    };
    final records = merge(
      {'title/t1': pack(title(9))},
      {'title/t1': pack(title(9, notes: 'Заметка с телефона'))},
      {'title/t1': pack(title(10)), 'mark/t1/manual:1:10': '1'},
    );
    final file = File('${folder.path}/library.json');
    await file.writeAsString(jsonEncode({'records': records}));
    final library = MobileLibrary(file, persist: false);
    try {
      await library.load();
      final loaded = library.title('t1')!;
      expect(loaded['Notes'], 'Заметка с телефона');
      expect(library.releasedCount(loaded), 10);
      expect(library.seen(loaded), 1);
      expect(library.releasedEpisodes(loaded).first['Key'], 'catalog-1');
      expect(library.releaseSummary(loaded), 'Вышло 10 из 12');
    } finally {
      library.dispose();
      folder.deleteSync(recursive: true);
    }
  });

  test(
    'profile fields migrate, sync independently, and can be cleared',
    () async {
      const key = 'local-test-profile-sync-key-0000000';
      final folder = Directory.systemTemp.createTempSync(
        'lettlist-profile-sync-',
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final bridge = LibraryBridge(folder, key);
      server.listen(bridge.handle);
      final url = 'http://127.0.0.1:${server.port}';
      final firstFile = File('${folder.path}/first.json');
      final secondFile = File('${folder.path}/second.json');
      firstFile.writeAsStringSync(
        jsonEncode({
          'profile': {
            'name': 'Мария Иванова',
            'handle': '@maria',
            'deviceId': 'a' * 32,
          },
        }),
      );
      secondFile.writeAsStringSync(
        jsonEncode({
          'profile': {
            'name': 'Старое имя',
            'handle': 'old',
            'deviceId': 'b' * 32,
          },
        }),
      );
      final first = MobileLibrary(firstFile);
      final second = MobileLibrary(secondFile);
      final restored = MobileLibrary(secondFile);
      try {
        await first.load();
        await second.load();
        await first.configure(url, key);
        await second.configure(url, key);
        expect(second.profileName, 'Мария Иванова');
        expect(second.profileHandle, 'maria');

        await first.setProfile('Мария', null);
        await second.setProfile(null, '@maria_new');
        await Future.wait([first.sync(), second.sync()]);
        await Future.wait([first.sync(), second.sync()]);
        expect(first.profileHandle, 'maria_new');
        expect(second.profileName, 'Мария');

        await second.setProfile(null, '');
        await second.sync();
        await first.sync();
        expect(first.profileName, 'Мария');
        expect(first.profileHandle, isEmpty);
        await restored.load();
        expect(restored.profileName, 'Мария');
        expect(restored.profileHandle, isEmpty);
        expect(first.profileDeviceId, 'a' * 32);
        expect(restored.profileDeviceId, 'b' * 32);
        final snapshot = jsonDecode(
          File('${folder.path}/library.json').readAsStringSync(),
        );
        expect(snapshot['records'], {
          'profile/name': 'Мария',
          'profile/handle': '',
        });
      } finally {
        await Future.wait([first.flush(), second.flush(), restored.flush()]);
        first.dispose();
        second.dispose();
        restored.dispose();
        await server.close(force: true);
        folder.deleteSync(recursive: true);
      }
    },
  );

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

  test(
    'notes and sequel date sync across bridge between two clients',
    () async {
      const key = 'local-test-key-notes-0000000000000';
      final folder = Directory.systemTemp.createTempSync(
        'lettlist-notes-sync-',
      );
      final bridge = LibraryBridge(folder, key);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        // The Python bridge reads PUT bodies by Content-Length.
        if (request.method == 'PUT' && request.contentLength < 0) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        await bridge.handle(request);
      });
      final pc = MobileLibrary(File('${folder.path}/pc.json'));
      final phone = MobileLibrary(File('${folder.path}/phone.json'));
      final url = 'http://127.0.0.1:${server.port}';
      try {
        final item = newTitle('Frieren');
        final titleId = item['Id'] as String;
        final sequelAt = ticks(DateTime(2027, 4, 10, 10));
        pc.putTitle(item);
        pc.setTitleNotes(titleId, 'Смотреть вечером с чаем');
        pc.setSequelDate(titleId, sequelAt);

        await pc.configure(url, key);
        expect(pc.syncError, isNull);
        await phone.configure(url, key);
        expect(phone.title(titleId)?['Notes'], 'Смотреть вечером с чаем');
        expect(phone.title(titleId)?['SequelDate'], sequelAt);

        phone.setTitleNotes(titleId, 'Обновлено с телефона');
        phone.setSequelDate(titleId, 0);
        await phone.sync();
        await pc.sync();
        expect(pc.title(titleId)?['Notes'], 'Обновлено с телефона');
        expect(pc.title(titleId)?['SequelDate'], 0);
      } finally {
        await Future.wait([pc.flush(), phone.flush()]);
        pc.dispose();
        phone.dispose();
        await server.close(force: true);
        folder.deleteSync(recursive: true);
      }
    },
  );

  test(
    'collection helpers and totalWatchedMinutes cover watched and time events',
    () async {
      final folder = Directory.systemTemp.createTempSync('lettlist-cols-');
      final file = File('${folder.path}/library.json');
      final timeEvent = {
        'Id': 'ev-time-1',
        'TitleId': 't-show',
        'TitleName': 'Show A',
        'At': ticks(DateTime.now()),
        'Action': 'time',
        'EpisodeKey': null,
        'Description': null,
        'Minutes': 15,
      };
      file.writeAsStringSync(
        jsonEncode({
          'records': {'event/ev-time-1': jsonEncode(timeEvent)},
        }),
      );
      final library = MobileLibrary(file);
      try {
        await library.load();
        final showA = {
          ...newTitle('Show A'),
          'Id': 't-show',
          'Kind': 'Аниме',
          'Collection': 'Весна',
          'Episodes': [
            {'Key': 'ep1', 'Season': 1, 'Number': 1, 'Minutes': 24},
          ],
        };
        final mangaB = {
          ...newTitle('Manga B'),
          'Id': 't-manga',
          'Kind': 'Манга',
          'Collection': 'Весна',
        };
        final showC = {
          ...newTitle('Show C'),
          'Id': 't-other',
          'Kind': 'Сериал',
          'Collection': 'Осень',
        };
        library.putTitle(showA);
        library.putTitle(mangaB);
        library.putTitle(showC);
        library.mark(showA, library.episodes(showA).first, true);

        expect(library.totalWatchedMinutes(), 39);

        library.renameCollection('Весна', 'Весна 2026', onlyCategory: 'Тайтлы');
        expect(library.title('t-show')?['Collection'], 'Весна 2026');
        expect(library.title('t-manga')?['Collection'], 'Весна');

        library.clearCollection('Весна 2026');
        expect(library.title('t-show'), isNotNull);
        expect(library.title('t-show')?['Collection'], isNull);

        library.removeCollection('Осень');
        expect(library.title('t-other'), isNull);
        expect(library.title('t-manga'), isNotNull);
      } finally {
        await library.flush();
        library.dispose();
        folder.deleteSync(recursive: true);
      }
    },
  );

  test('WatchParts filters optional and unreleased episodes and prevents premature done', () async {
    final folder = Directory.systemTemp.createTempSync('lettlist-watchparts-');
    final library = MobileLibrary(
      File('${folder.path}/mobile.json'),
      persist: false,
    );
    try {
      await library.load();

      final airingTitle = {
        ...newTitle('Свадьба светлячков'),
        'Id': 't-airing',
        'Kind': 'Аниме',
        'Episodes': [
          for (var n = 1; n <= 12; n++)
            {
              'Key': 'manual:1:$n',
              'Season': 1,
              'Number': n,
              'Name': null,
              'Date': null,
              'Minutes': 22,
            },
          for (var n = 1; n <= 4; n++)
            {
              'Key': 'manual:-1:$n',
              'Season': -1,
              'Number': n,
              'Name': null,
              'Date': null,
              'Minutes': 1,
              'PartName': 'Спецвыпуски',
            },
        ],
        'WatchParts': [
          {
            'Season': 1,
            'Name': 'Свадьба светлячков',
            'Kind': 'Сезон',
            'Required': true,
            'Primary': true,
            'Released': 9,
            'Total': 12,
            'Airing': true,
          },
          {
            'Season': -1,
            'Name': 'Спецвыпуски',
            'Kind': 'ONA',
            'Required': false,
            'Primary': false,
            'Released': 4,
            'Total': 4,
            'Airing': false,
          },
        ],
      };
      library.putTitle(airingTitle);

      // Unreleased episodes (10..12) are excluded from releasedEpisodes,
      // while optional specials (-1:1..4) are included in releasedEpisodes
      // but excluded from required count/next/seen.
      expect(library.releasedEpisodes(airingTitle).length, 13);
      expect(library.releasedCount(airingTitle), 9);
      expect(library.plannedCount(airingTitle), 12);
      expect(library.seen(airingTitle), 0);
      expect(library.waitsForRelease(airingTitle), isTrue);
      expect(library.releaseSummary(airingTitle), 'Вышло 9 из 12');
      expect(library.queueMinutes(), (
        total: 264,
        remaining: 264,
        incomplete: false,
      ));
      expect(library.seasonLabel(airingTitle, 1), 'Свадьба светлячков');
      expect(
        library.seasonLabel(airingTitle, -1),
        'Спецвыпуски · необязательно',
      );
      expect(
        episodeLabel(library.releasedEpisodes(airingTitle).last),
        'Спецвыпуски · Серия 4',
      );

      // Mark specials watched: should not count towards required seen/next.
      for (final ep in library.releasedEpisodes(airingTitle)) {
        if (ep['Season'] == -1) library.mark(airingTitle, ep, true);
      }
      expect(library.seen(airingTitle), 0);
      expect(library.next(airingTitle)?['Key'], 'manual:1:1');

      // Mark all 9 released required episodes watched: status stays watching.
      for (final ep in library.requiredEpisodes(airingTitle)) {
        library.mark(airingTitle, ep, true);
      }
      expect(library.seen(airingTitle), 9);
      expect(library.next(airingTitle), isNull);
      expect(library.status('t-airing'), 'watching');
      expect(library.queueMinutes(), (
        total: 264,
        remaining: 66,
        incomplete: false,
      ));

      // Finished title: marking final required episode sets status to done
      // even when optional specials exist.
      final finishedTitle = {
        ...airingTitle,
        'Id': 't-finished',
        'WatchParts': [
          {
            'Season': 1,
            'Name': 'Свадьба светлячков',
            'Kind': 'Сезон',
            'Required': true,
            'Primary': true,
            'Released': 12,
            'Total': 12,
            'Airing': false,
          },
          {
            'Season': -1,
            'Name': 'Спецвыпуски',
            'Kind': 'ONA',
            'Required': false,
            'Primary': false,
            'Released': 4,
            'Total': 4,
            'Airing': false,
          },
        ],
      };
      library.putTitle(finishedTitle);
      expect(library.waitsForRelease(finishedTitle), isFalse);
      expect(library.releaseSummary(finishedTitle), isNull);
      for (final ep in library.requiredEpisodes(finishedTitle)) {
        library.mark(finishedTitle, ep, true);
      }
      expect(library.seen(finishedTitle), 12);
      expect(library.status('t-finished'), 'done');
      expect(library.queueMinutes(), (
        total: 528,
        remaining: 66,
        incomplete: false,
      ));

      // Title without WatchParts keeps legacy behavior.
      final plainTitle = {
        ...newTitle('Plain Show'),
        'Id': 't-plain',
        'Episodes': [
          {'Key': 'ep1', 'Season': 1, 'Number': 1, 'Minutes': 24},
          {'Key': 'ep2', 'Season': 1, 'Number': 2, 'Minutes': 24},
        ],
      };
      library.putTitle(plainTitle);
      expect(library.releasedCount(plainTitle), 2);
      expect(library.seasonLabel(plainTitle, 1), 'Сезон 1');
      library.mark(plainTitle, library.episodes(plainTitle)[0], true);
      expect(library.status('t-plain'), 'watching');
      library.mark(plainTitle, library.episodes(plainTitle)[1], true);
      expect(library.status('t-plain'), 'done');
    } finally {
      await library.flush();
      library.dispose();
      folder.deleteSync(recursive: true);
    }
  });
}
