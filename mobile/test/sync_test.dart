import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';

import '../../bridge/bin/bridge.dart';

void main() {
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

  test(
    'WatchParts filters optional and unreleased episodes and prevents premature done',
    () async {
      final folder = Directory.systemTemp.createTempSync(
        'lettlist-watchparts-',
      );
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
    },
  );

  test(
    'recursive task subtasks, queue reorder, and storage folder switching persist',
    () async {
      final root = Directory.systemTemp.createTempSync('lettlist-tree-');
      final altDir = Directory('${root.path}/moved');
      final library = MobileLibrary(File('${root.path}/library.json'));
      try {
        await library.load();
        library.putTask({'Id': 'task1', 'Name': 'Main Task', 'Done': false});
        library.addSubtask('task1', name: 'Step 1');
        final topNodes = library.subtasksOf(library.task('task1')!);
        expect(topNodes.length, 1);
        final step1Id = topNodes.first['Id'] as String;

        library.addSubtask('task1', parentSubtaskId: step1Id, name: 'Sub 1.1');
        expect(library.subtaskCounts(library.task('task1')!), (
          done: 0,
          total: 2,
        ));

        final nestedId =
            (library.subtasksOf(library.task('task1')!).first['Children']
                    as List)
                .first['Id']
                as String;
        library.toggleSubtask('task1', nestedId, true);
        library.renameSubtask('task1', step1Id, 'Step One');
        expect(library.subtaskCounts(library.task('task1')!), (
          done: 1,
          total: 2,
        ));

        final t1 = {...newTitle('Alpha'), 'Id': 'a1'};
        final t2 = {...newTitle('Beta'), 'Id': 'b2'};
        library.putTitle(t1);
        library.putTitle(t2);
        library.setStatus('b2', 'watching');
        library.reorderTitle('Тайтлы', ['b2', 'a1'], 'a1', 'b2');
        expect(library.titleOrderFor('Тайтлы'), ['a1', 'b2']);

        await library.switchStorageDirectory(
          altDir,
          migrateCurrent: true,
          persistPointer: false,
        );
        expect(File('${altDir.path}/library.json').existsSync(), isTrue);

        final reopened = MobileLibrary(File('${altDir.path}/library.json'));
        await reopened.load();
        final reloadedTask = reopened.task('task1')!;
        expect(reopened.subtaskCounts(reloadedTask), (done: 1, total: 2));
        expect(
          reopened.subtasksOf(reloadedTask).first['Name'],
          'Step One',
        );
        expect(reopened.titleOrderFor('Тайтлы'), ['a1', 'b2']);

        reopened.removeSubtask('task1', nestedId);
        expect(reopened.subtaskCounts(reopened.task('task1')!), (
          done: 0,
          total: 1,
        ));

        // Fractional rating persists and decoded cache reflects mutations immediately.
        reopened.setTitleRating('a1', 8.5);
        expect(reopened.titleRating(reopened.title('a1')!), 8.5);
        expect(
          reopened.titles.firstWhere((e) => e['Id'] == 'a1')['Rating'],
          8.5,
        );
        reopened.setTitleRating('a1', 7.34);
        expect(reopened.titleRating(reopened.title('a1')!), 7.3);
        expect(formatRating(9.0), '9');
        expect(formatRating(8.5), '8.5');
        await reopened.flush();
        reopened.dispose();

        final reloadedAgain = MobileLibrary(File('${altDir.path}/library.json'));
        await reloadedAgain.load();
        expect(reloadedAgain.titleRating(reloadedAgain.title('a1')!), 7.3);
        reloadedAgain.setTitleRating('a1', null);
        expect(reloadedAgain.titleRating(reloadedAgain.title('a1')!), isNull);
        reloadedAgain.putTitleWithStatus({
          ...newTitle('Просмотрено вручную'),
          'Id': 'done-1',
          'Collection': 'просмотренное',
          'WatchedDate': '12.05.2021',
          'Rating': 9.1,
        }, 'done');
        expect(reloadedAgain.status('done-1'), 'done');
        expect(reloadedAgain.title('done-1')?['Collection'], 'просмотренное');
        expect(reloadedAgain.title('done-1')?['WatchedDate'], '12.05.2021');
        reloadedAgain.setWatchedDate('done-1', '13.05.2021');
        expect(reloadedAgain.title('done-1')?['WatchedDate'], '13.05.2021');

        // Date parser, auto WatchedDate, and watch-time estimator.
        expect(parseWatchedDate('15.12.26'), DateTime(2026, 12, 15));
        expect(parseWatchedDate('12.05.2021'), DateTime(2021, 5, 12));
        expect(parseWatchedDate('5 августа 2022'), DateTime(2022, 8, 5));
        expect(parseWatchedDate('декабрь 2020'), DateTime(2020, 12, 15));
        expect(parseWatchedDate('в 2020'), DateTime(2020, 6, 15));
        expect(parseWatchedDate('до марта 2019'), isNull);

        reloadedAgain.setStatus('a1', 'done');
        expect(
          parseWatchedDate(reloadedAgain.title('a1')?['WatchedDate']),
          isNotNull,
        );

        final ongoing = {
          ...newTitle('Airing Show'),
          'Id': 'air-1',
          'Episodes': [
            {'Key': 'e1', 'Season': 1, 'Number': 1, 'Minutes': 24},
          ],
          'WatchParts': [
            {
              'Season': 1,
              'Name': 'Season 1',
              'Required': true,
              'Released': 1,
              'Total': 12,
              'Airing': true,
            },
          ],
        };
        reloadedAgain.putTitle(ongoing);
        reloadedAgain.mark(ongoing, reloadedAgain.episodes(ongoing).first, true);
        expect(reloadedAgain.status('air-1'), 'watching');
        expect(reloadedAgain.title('air-1')?['WatchedDate'], isNull);

        final retroResult = await reloadedAgain.estimateWatchedTimes(
          lookupOverride: (item) async =>
              item['Id'] == 'done-1' ? (episodes: 12, duration: 24) : null,
        );
        expect(retroResult.updated, 1);
        expect(retroResult.remaining, 0);
        final doneTitle = reloadedAgain.title('done-1')!;
        expect(reloadedAgain.episodes(doneTitle).length, 12);
        expect(reloadedAgain.seen(doneTitle), 12);
        final retroEvents = reloadedAgain.history
            .where((e) => e['TitleId'] == 'done-1' && e['Action'] == 'time')
            .toList();
        expect(retroEvents.length, 1);
        expect(retroEvents.single['Minutes'], 288);
        expect(retroEvents.single['Episodes'], 12);
        expect(
          fromTicks(retroEvents.single['At'] as int).year,
          2021,
        );
        // Second call is idempotent.
        final secondRetro = await reloadedAgain.estimateWatchedTimes(
          lookupOverride: (_) async => (episodes: 12, duration: 24),
        );
        expect(secondRetro.updated, 0);
        expect(secondRetro.remaining, 0);

        // Batch limit reports remaining count cleanly.
        reloadedAgain.putTitleWithStatus({
          ...newTitle('Batch One'),
          'Id': 'done-b1',
          'WatchedDate': 'декабрь 2020',
        }, 'done');
        reloadedAgain.putTitleWithStatus({
          ...newTitle('Batch Two'),
          'Id': 'done-b2',
          'WatchedDate': 'в 2020',
        }, 'done');
        final batch1 = await reloadedAgain.estimateWatchedTimes(
          maxCatalogLookups: 1,
          lookupOverride: (_) async => (episodes: 10, duration: 20),
        );
        expect(batch1.updated, 1);
        expect(batch1.remaining, 1);
        final batch2 = await reloadedAgain.estimateWatchedTimes(
          maxCatalogLookups: 1,
          lookupOverride: (_) async => (episodes: 10, duration: 20),
        );
        expect(batch2.updated, 1);
        expect(batch2.remaining, 0);

        // 5-criteria note parser & load() migration tests.
        expect(
          parseRatingCriteriaFromNotes('''
Дата просмотра: 23.10.26

х / 100
Сюжет: 78
Персонажи: 63
Визуал: 65
Звук: 71
Темп: 55

Оценка: 66.4

Отзыв:
Сюжет: 10 (ignore review text)
'''),
          {
            'plot': 7.8,
            'characters': 6.3,
            'visual': 6.5,
            'sound': 7.1,
            'pacing': 5.5,
          },
        );
        expect(
          parseRatingCriteriaFromNotes('''
х / 100
Сюжет: 74
Персонажи: 75
Визуал: 85
Темп: 80
Оценка: 78.5
'''),
          {
            'plot': 7.4,
            'characters': 7.5,
            'visual': 8.5,
            'pacing': 8.0,
          },
        );
        expect(
          parseRatingCriteriaFromNotes('''
х / 30
Рисовка: 28
Сюжет: 29
Интерес: 30
Персонажи: 26
'''),
          {
            'plot': 9.7,
            'characters': 8.7,
            'visual': 9.3,
            'pacing': 10.0,
          },
        );
        expect(
          parseRatingCriteriaFromNotes('''
х / 3
Рисовка: 3
Сюжет: 2
Вовлеченность: 2
Персонажи: 2
'''),
          {
            'plot': 6.7,
            'characters': 6.7,
            'visual': 10.0,
            'pacing': 6.7,
          },
        );
        expect(
          parseRatingCriteriaFromNotes('''
х / 3
Сюжет: 3
Интерес: 2
Персонажи: 1
'''),
          {
            'plot': 10.0,
            'characters': 3.3,
            'pacing': 6.7,
          },
        );

        reloadedAgain.putTitleWithStatus({
          ...newTitle('Импорт критериев (без оценки)'),
          'Id': 'crit-no-rating',
          'Notes': 'х / 100\nСюжет: 80\nПерсонажи: 60\nОтзыв:\nХорошо.',
        }, 'done');
        reloadedAgain.putTitleWithStatus({
          ...newTitle('Импорт критериев (с оценкой)'),
          'Id': 'crit-with-rating',
          'Rating': 9.4,
          'Notes': 'х / 100\nСюжет: 80\nПерсонажи: 60\nОтзыв:\nОк.',
        }, 'done');
        await reloadedAgain.flush();
        reloadedAgain.dispose();

        final migrated = MobileLibrary(File('${altDir.path}/library.json'));
        await migrated.load();
        final c1 = migrated.title('crit-no-rating')!;
        expect(migrated.titleRatingCriteria(c1), {'plot': 8.0, 'characters': 6.0});
        expect(migrated.titleRating(c1), 7.0);
        final c2 = migrated.title('crit-with-rating')!;
        expect(migrated.titleRatingCriteria(c2), {'plot': 8.0, 'characters': 6.0});
        // Existing rating preserved during migration.
        expect(migrated.titleRating(c2), 9.4);

        // Live updates via setTitleRatingCriterion & clear via setTitleRating(null).
        migrated.setTitleRatingCriterion('crit-no-rating', 'visual', 9.5);
        expect(
          migrated.titleRating(migrated.title('crit-no-rating')!),
          MobileLibrary.averageRatingCriteria({'plot': 8.0, 'characters': 6.0, 'visual': 9.5}),
        );
        migrated.setTitleRatingCriterion('crit-no-rating', 'visual', null);
        expect(migrated.titleRating(migrated.title('crit-no-rating')!), 7.0);
        migrated.setTitleRating('crit-no-rating', null);
        expect(migrated.titleRating(migrated.title('crit-no-rating')!), isNull);
        expect(
          migrated.titleRatingCriteria(migrated.title('crit-no-rating')!),
          isEmpty,
        );

        await migrated.flush();
        migrated.dispose();

        // Reload is idempotent.
        final reloadedThird = MobileLibrary(File('${altDir.path}/library.json'));
        await reloadedThird.load();
        expect(
          reloadedThird.titleRatingCriteria(reloadedThird.title('crit-no-rating')!),
          {'plot': 8.0, 'characters': 6.0},
        );

        // Language setting persists across reload and updates runtime localization.
        reloadedThird.setLanguage('en');
        expect(reloadedThird.language, 'en');
        expect(LettL10n.isEn, isTrue);
        expect(tr('Очередь просмотра'), 'Watch Queue');
        await reloadedThird.flush();
        reloadedThird.dispose();

        final reloadedFourth = MobileLibrary(File('${altDir.path}/library.json'));
        await reloadedFourth.load();
        expect(reloadedFourth.language, 'en');
        expect(LettL10n.isEn, isTrue);
        reloadedFourth.setLanguage('ru');
        expect(reloadedFourth.language, 'ru');
        expect(LettL10n.isEn, isFalse);
        await reloadedFourth.flush();
        reloadedFourth.dispose();
      } finally {
        await library.flush();
        library.dispose();
        root.deleteSync(recursive: true);
      }
    },
  );

  test(
    'Ukrainian localization has full key parity, translates helpers, and persists across reload',
    () async {
      addTearDown(() => LettL10n.setLanguageMode('ru'));

      expect(LettL10n.missingUkKeys, isEmpty);

      LettL10n.setLanguageMode('uk');
      expect(LettL10n.lang, 'uk');
      expect(LettL10n.isUk, isTrue);
      expect(LettL10n.isEn, isFalse);
      expect(LettL10n.locale, const Locale('uk'));

      expect(tr('Очередь просмотра'), 'Черга перегляду');
      expect(tr('Дела'), 'Справи');
      expect(tr('Статистика'), 'Статистика');
      expect(tr('Ещё'), 'Ще');
      expect(tr('Настройки'), 'Налаштування');
      expect(tr('Язык'), 'Мова');

      final queueSubtitle = trQueueSubtitle(2, 5);
      expect(queueSubtitle, isNotEmpty);
      expect(queueSubtitle, contains('дивлюся'));
      expect(queueSubtitle, contains('у планах'));

      final tasksSubtitle = trTasksSubtitle(1, 3);
      expect(tasksSubtitle, isNotEmpty);
      expect(tasksSubtitle, contains('відкрито'));
      expect(tasksSubtitle, contains('виконано'));

      expect(trDurationMinutes(90), '1 год 30 хв');
      expect(trOptionalPart('OVA'), 'OVA · необов’язково');

      final syncToast = trSyncToast(2, 1);
      expect(syncToast, isNotEmpty);
      expect(syncToast, contains('Синхронізацію завершено'));

      expect(trLanguageModeName('uk'), 'Українська');

      final dir = Directory.systemTemp.createTempSync('lettlist-uk-l10n-');
      addTearDown(() => dir.deleteSync(recursive: true));

      final file = File('${dir.path}/library.json');
      final lib = MobileLibrary(file);
      try {
        await lib.load();
        lib.setLanguage('uk');
        expect(lib.effectiveLocale, const Locale('uk'));
      } finally {
        await lib.flush();
        lib.dispose();
      }

      LettL10n.setLanguageMode('ru');
      final reloaded = MobileLibrary(file);
      try {
        await reloaded.load();
        expect(reloaded.language, 'uk');
        expect(LettL10n.isUk, isTrue);
      } finally {
        await reloaded.flush();
        reloaded.dispose();
      }
    },
  );
}
