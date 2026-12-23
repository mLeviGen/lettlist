import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';

Fields _title(String id) => {
  'Id': id,
  'Name': 'Тайтл $id',
  'Kind': 'Аниме',
  'Episodes': [
    for (var n = 1; n <= 12; n++)
      {'Key': 'e$n', 'Season': 1, 'Number': n, 'Name': 'Серия $n'},
  ],
};

Map<String, dynamic> _stored(File file) =>
    (jsonDecode(file.readAsStringSync()) as Map)['records']
        as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File file;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lettlist-saving-');
    file = File('${root.path}/library.json');
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('после flush на диске самая последняя отметка из серии', () async {
    final library = MobileLibrary(file);
    addTearDown(library.dispose);
    library.putTitle(_title('a'));
    final title = library.title('a')!;
    for (final episode in library.episodes(title)) {
      library.mark(title, episode, true);
    }
    await library.flush();
    final records = _stored(file);
    for (var n = 1; n <= 12; n++) {
      expect(records['mark/a/e$n'], '1');
    }
    expect(records['status/a'], 'done');
    expect(File('${file.path}.tmp').existsSync(), isFalse);
  });

  test('правка во время записи тоже попадает на диск', () async {
    final library = MobileLibrary(file);
    addTearDown(library.dispose);
    library.putTitle(_title('a'));
    // Первая запись уже ушла в фон.
    await Future<void>.delayed(Duration.zero);
    library.putTitle(_title('b'));
    library.setStatus('b', 'watching');
    await library.flush();
    expect(_stored(file)['status/b'], 'watching');
  });

  test('поздняя правка не пишет в новую папку данных', () async {
    final library = MobileLibrary(file);
    addTearDown(library.dispose);
    library.putTitle(_title('a'));
    final other = File('${root.path}/other.json');
    library.file = other;
    library.putTitle(_title('b'));
    await library.flush();
    expect(_stored(file).containsKey('title/b'), isFalse);
    expect(_stored(other).containsKey('title/b'), isTrue);
  });

  test('ошибка записи видна и пропадает после удачной', () async {
    final library = MobileLibrary(File('${root.path}/busy'));
    addTearDown(library.dispose);
    // На месте файла папка: заменить её нельзя.
    final blocker = Directory('${root.path}/busy')..createSync();
    File('${blocker.path}/x').writeAsStringSync('x');
    library.putTitle(_title('a'));
    await library.flush();
    expect(library.storageError, isNotNull);
    blocker.deleteSync(recursive: true);
    var notified = 0;
    library.putTitle(_title('b'));
    library.addListener(() => notified++);
    await library.flush();
    expect(library.storageError, isNull);
    expect(notified, 1);
  });

  test('после отметки остальные записи не разбираются заново', () {
    final library = MobileLibrary(file, persist: false);
    addTearDown(library.dispose);
    library.putTitle(_title('a'));
    library.putTitle(_title('b'));
    final a = library.title('a')!;
    final b = library.title('b')!;
    library.putTitle({..._title('b'), 'Name': 'Новое имя'});
    expect(library.title('a'), same(a));
    expect(library.title('b'), isNot(same(b)));
    expect(
      library.titles.firstWhere((t) => t['Id'] == 'b')['Name'],
      'Новое имя',
    );
    library.removeTitle('b');
    expect(library.title('b'), isNull);
    expect(library.titles, hasLength(1));
  });

  test('синхронизация без новостей не перерисовывает окно', () async {
    HttpOverrides.global = null;
    var body = jsonEncode({
      'records': {'status/x': 'planned'},
    });
    var tag = '"1"';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      final response = request.response;
      if (request.method == 'GET' &&
          request.headers.value(HttpHeaders.ifNoneMatchHeader) == tag) {
        response.statusCode = HttpStatus.notModified;
      } else {
        response.headers.set(HttpHeaders.etagHeader, tag);
        response.write(body);
      }
      await response.close();
    });
    final library = MobileLibrary(file);
    addTearDown(library.dispose);
    await library.configure('http://127.0.0.1:${server.port}', 'k' * 32);
    await library.sync();
    await library.sync();
    expect(library.syncError, isNull);

    var window = 0;
    var status = 0;
    library.addListener(() => window++);
    library.withSyncStatus.addListener(() => status++);
    await library.sync();
    expect(window, 0);
    expect(status, greaterThan(0));

    body = jsonEncode({
      'records': {'status/x': 'done'},
    });
    tag = '"2"';
    await library.sync();
    expect(library.status('x'), 'done');
    expect(window, greaterThan(0));

    window = 0;
    await server.close(force: true);
    await library.sync();
    expect(library.syncError, isNotNull);
    expect(window, 1);
    await library.sync();
    expect(window, 1);
    await library.flush();
  });
}
