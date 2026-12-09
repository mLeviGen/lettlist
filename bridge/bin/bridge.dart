import 'dart:convert';
import 'dart:io';
import 'dart:math';

const maxBody = 16 * 1024 * 1024;
final _random = Random.secure();

String secret([int length = 32]) => base64Url
    .encode(List.generate(length, (_) => _random.nextInt(256)))
    .replaceAll('=', '');

bool sameSecret(String candidate, String expected) {
  final a = utf8.encode(candidate);
  final b = utf8.encode(expected);
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

Map<String, String> readRecords(Object? value) {
  if (value is! Map || value.length > 100000) throw const FormatException();
  return value.map((key, entry) {
    if (key is! String || key.isEmpty || key.length > 512 || entry is! String) {
      throw const FormatException();
    }
    return MapEntry(key, entry);
  });
}

class LibraryBridge {
  LibraryBridge(this.folder, this.key);

  final Directory folder;
  final String key;
  Map<String, String> _records = {};
  String _etag = '"${secret(12)}"';
  Future<void> _writes = Future.value();

  File get _data => File('${folder.path}/library.json');

  Future<void> load() async {
    if (!await _data.exists()) return;
    final value = jsonDecode(await _data.readAsString()) as Map;
    _records = readRecords(value['records']);
    _etag = value['etag'] as String;
  }

  Future<void> handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (request.method == 'GET' && path == '/v1/ping') {
        return await _reply(request, 200, {
          'service': 'lettlist',
          'version': 1,
        });
      }
      if (path != '/v1/library') return await _reply(request, 404);
      final authorization = request.headers.value(
        HttpHeaders.authorizationHeader,
      );
      if (authorization == null ||
          !authorization.startsWith('Bearer ') ||
          !sameSecret(authorization.substring(7), key)) {
        return await _reply(request, 401);
      }
      switch (request.method) {
        case 'GET':
          request.response.headers.set(HttpHeaders.etagHeader, _etag);
          if (request.headers.value(HttpHeaders.ifNoneMatchHeader) == _etag) {
            return await _reply(request, 304);
          }
          return await _reply(request, 200, {'records': _records});
        case 'PUT':
          final expected = request.headers.value(HttpHeaders.ifMatchHeader);
          if (expected == null) return await _reply(request, 428);
          if (request.contentLength > maxBody)
            return await _reply(request, 413);
          final bytes = <int>[];
          await for (final part in request.timeout(
            const Duration(seconds: 15),
          )) {
            if (bytes.length + part.length > maxBody)
              return await _reply(request, 413);
            bytes.addAll(part);
          }
          final value = jsonDecode(utf8.decode(bytes));
          if (value is! Map) return await _reply(request, 400);
          final records = readRecords(value['records']);
          final write = _writes.then((_) async {
            if (expected != _etag) return 409;
            final revision = '"${secret(12)}"';
            final temp = File('${_data.path}.tmp');
            await temp.writeAsString(
              jsonEncode({'etag': revision, 'records': records}),
              flush: true,
            );
            await temp.rename(_data.path);
            _records = records;
            _etag = revision;
            return 204;
          });
          _writes = write.then<void>((_) {}, onError: (Object _) {});
          return await _reply(request, await write);
        default:
          request.response.headers.set(HttpHeaders.allowHeader, 'GET, PUT');
          return await _reply(request, 405);
      }
    } on FormatException {
      return await _reply(request, 400);
    } on FileSystemException {
      stderr.writeln('Не удалось сохранить данные моста.');
      return await _reply(request, 503);
    } catch (error) {
      stderr.writeln('Ошибка обмена: ${error.runtimeType}');
      return await _reply(request, 400);
    }
  }

  Future<void> _reply(
    HttpRequest request,
    int code, [
    Map<String, Object>? value,
  ]) async {
    final response = request.response;
    response.statusCode = code;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (value != null) {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(value));
    }
    try {
      await response.close();
    } on HttpException {
      // The client may leave while its write is being committed.
    }
  }
}

Future<void> main(List<String> arguments) async {
  final env = Platform.environment;
  String? option(String name) {
    final index = arguments.indexOf(name);
    if (index < 0) return null;
    if (index + 1 >= arguments.length)
      throw FormatException('Укажите значение $name');
    return arguments[index + 1];
  }

  if (arguments.contains('--help')) {
    print('LettList Bridge: --host 0.0.0.0 --port 4535 --data-dir <путь>');
    return;
  }
  try {
    final host = option('--host') ?? env['LETTLIST_BRIDGE_HOST'] ?? '0.0.0.0';
    final port = int.parse(
      option('--port') ?? env['LETTLIST_BRIDGE_PORT'] ?? '4535',
    );
    final base = Platform.isWindows
        ? env['LOCALAPPDATA'] ?? Directory.current.path
        : env['XDG_DATA_HOME'] ??
              '${env['HOME'] ?? Directory.current.path}/.local/share';
    final folder = Directory(
      option('--data-dir') ??
          env['LETTLIST_BRIDGE_DATA'] ??
          '$base/LettListBridge',
    );
    await folder.create(recursive: true);
    final keyFile = File('${folder.path}/bridge-key.txt');
    var key = env['LETTLIST_BRIDGE_KEY']?.trim();
    final displayKey = key == null;
    if (key == null && await keyFile.exists())
      key = (await keyFile.readAsString()).trim();
    if (key == null) {
      key = secret();
      await keyFile.writeAsString('$key\n', flush: true);
    }
    if (key.length < 24 || !RegExp(r'^[!-~]+$').hasMatch(key)) {
      throw const FormatException(
        'Ключ моста должен содержать от 24 печатных ASCII-символов без пробелов.',
      );
    }

    final bridge = LibraryBridge(folder, key);
    await bridge.load();
    final server = await HttpServer.bind(host, port);
    server.idleTimeout = const Duration(seconds: 20);
    server.listen(
      bridge.handle,
      onError: (Object e) => stderr.writeln(e.runtimeType),
    );
    print('LettList Bridge · порт ${server.port}');
    print('На этом ПК: http://127.0.0.1:${server.port}');
    if (host != '127.0.0.1' && host != '::1') {
      final adapters = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final address in adapters.expand((i) => i.addresses)) {
        print('Для телефона: http://${address.address}:${server.port}');
      }
    }
    if (displayKey) print('Ключ: $key');
  } on Object catch (error) {
    stderr.writeln('Мост не запустился: $error');
    exitCode = 1;
  }
}
