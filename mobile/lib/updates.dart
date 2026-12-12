import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'themes.dart';
import 'ui_parts.dart';
import 'haptics.dart';

final class AppVersion implements Comparable<AppVersion> {
  const AppVersion._(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  factory AppVersion.parse(String value) {
    final match = RegExp(r'^v?(\d{1,8})\.(\d{1,8})\.(\d{1,8})$')
        .firstMatch(value.trim());
    if (match == null) throw const FormatException('Неверный номер версии.');
    return AppVersion._(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
  }

  @override
  int compareTo(AppVersion other) {
    final majorOrder = major.compareTo(other.major);
    if (majorOrder != 0) return majorOrder;
    final minorOrder = minor.compareTo(other.minor);
    return minorOrder != 0 ? minorOrder : patch.compareTo(other.patch);
  }

  @override
  String toString() => '$major.$minor.$patch';
}

// Set in the pilot APK only. Production builds follow the stable feed.
const _testReleaseTag = String.fromEnvironment('LETTLIST_UPDATE_TEST_TAG');

final class AndroidRelease {
  const AndroidRelease._(
    this.version,
    this.page,
    this.apk,
    this.size,
    this.sha256,
  );

  final AppVersion version;
  final Uri page;
  final Uri? apk;
  final int? size;
  final String? sha256;

  bool get canInstall => apk != null && size != null && sha256 != null;

  factory AndroidRelease.fromJson(
    Map<String, dynamic> data,
    List<String> abis, {
    String testTag = '',
  }) {
    final tag = data['tag_name'];
    final useTestRelease =
        testTag.isNotEmpty && tag == testTag && data['prerelease'] == true;
    if (tag is! String ||
        data['draft'] == true ||
        (testTag.isNotEmpty && !useTestRelease) ||
        (data['prerelease'] == true && !useTestRelease)) {
      throw const FormatException('Не удалось прочитать опубликованный релиз.');
    }

    final version = AppVersion.parse(
      useTestRelease ? tag.split('-').first : tag,
    );
    final path = ['mLeviGen', 'lettlist', 'releases'];
    Uri releaseUri(List<String> tail) => Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: [...path, ...tail],
    );

    final assets = data['assets'];
    final namePattern = RegExp(r'^LettList[\w.-]*\.apk$', caseSensitive: false);
    final files = <String, Map>{
      if (assets is List)
        for (final asset in assets)
          if (asset is Map &&
              asset['state'] == 'uploaded' &&
              asset['name'] is String &&
              namePattern.hasMatch(asset['name'] as String))
            asset['name'] as String: asset,
    };
    final names = files.keys;
    final abiPattern = RegExp(
      r'[-_](arm64-v8a|armeabi-v7a|x86_64|x86)(?=[-_.])',
      caseSensitive: false,
    );
    final genericPattern = RegExp(
      r'^(?:LettList\.apk|LettList[\w.-]*[-_](?:android|universal)\.apk)$',
      caseSensitive: false,
    );
    String? compatibleApk() {
      for (final abi in abis) {
        for (final name in names) {
          if (abiPattern.firstMatch(name)?[1]?.toLowerCase() == abi) {
            return name;
          }
        }
      }
      for (final name in names) {
        if (!abiPattern.hasMatch(name) && genericPattern.hasMatch(name)) {
          return name;
        }
      }
      return null;
    }

    final apk = compatibleApk();
    final digest = files[apk]?['digest'];
    final bytes = files[apk]?['size'];
    return AndroidRelease._(
      version,
      releaseUri(['tag', tag.trim()]),
      apk == null ? null : releaseUri(['download', tag.trim(), apk]),
      bytes is int && bytes > 0 && bytes <= 200 * 1024 * 1024 ? bytes : null,
      digest is String && RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest)
          ? digest.substring(7).toLowerCase()
          : null,
    );
  }
}

Future<AndroidRelease> fetchAndroidRelease(List<String> abis) async {
  const timeout = Duration(seconds: 8);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client
        .getUrl(
          Uri.https(
            'api.github.com',
            _testReleaseTag.isEmpty
                ? '/repos/mLeviGen/lettlist/releases/latest'
                : '/repos/mLeviGen/lettlist/releases/tags/$_testReleaseTag',
          ),
        )
        .timeout(timeout);
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
    request.headers.set(HttpHeaders.userAgentHeader, 'LettList-Android');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw const HttpException('GitHub Releases недоступен.');
    }
    final body = jsonDecode(await MobileLibrary.readBody(response));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('GitHub вернул некорректный релиз.');
    }
    return AndroidRelease.fromJson(body, abis, testTag: _testReleaseTag);
  } finally {
    client.close(force: true);
  }
}

Future<void> downloadAndroidUpdate(
  AndroidRelease release,
  Directory directory,
  void Function(double) onProgress, {
  http.Client? client,
}) async {
  if (!release.canInstall) throw const FormatException('APK нельзя проверить.');
  await directory.create(recursive: true);
  final target = File('${directory.path}/LettList-update.apk');
  final expectedSize = release.size!;
  final expectedHash = release.sha256!;
  Future<bool> matches(File file) async =>
      await file.exists() &&
      await file.length() == expectedSize &&
      (await sha256.bind(file.openRead()).first).toString() == expectedHash;

  if (await matches(target)) {
    onProgress(1);
    return;
  }
  final workspace = await directory.createTemp('download-');
  final staged = File('${workspace.path}/update.part');
  final httpClient = client ?? http.Client();
  const timeout = Duration(seconds: 25);
  try {
    var url = release.apk!;
    for (var redirects = 0; redirects < 4; redirects++) {
      final request = http.Request('GET', url)..followRedirects = false;
      final response = await httpClient.send(request).timeout(timeout);
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final next = Uri.tryParse(response.headers['location'] ?? '');
        if (next == null ||
            next.scheme != 'https' ||
            next.userInfo.isNotEmpty ||
            next.port != 443 ||
            !const {
              'release-assets.githubusercontent.com',
              'objects.githubusercontent.com',
            }.contains(next.host)) {
          throw const FormatException('Недопустимый адрес для скачивания APK.');
        }
        await response.stream.drain<void>().timeout(timeout);
        url = next;
        continue;
      }
      if (response.statusCode != HttpStatus.ok ||
          (response.contentLength != null &&
              response.contentLength != expectedSize)) {
        throw const HttpException('Не удалось скачать APK с GitHub.');
      }
      final output = await staged.open(mode: FileMode.writeOnly);
      try {
        var received = 0;
        await for (final chunk in response.stream.timeout(timeout)) {
          received += chunk.length;
          if (received > expectedSize) {
            throw const FormatException('Неверный размер APK.');
          }
          await output.writeFrom(chunk);
          onProgress(received / expectedSize);
        }
      } finally {
        await output.close();
      }
      if (!await matches(staged)) {
        throw const FormatException('APK не прошёл проверку.');
      }
      await staged.rename(target.path);
      return;
    }
    throw const HttpException('Слишком много перенаправлений.');
  } finally {
    if (client == null) httpClient.close();
    try {
      await workspace.delete(recursive: true);
    } on FileSystemException {
      // Android can clear unfinished downloads from the app cache.
    }
  }
}

class UpdatesPage extends StatefulWidget {
  const UpdatesPage({
    super.key,
    this.loadRelease = fetchAndroidRelease,
    this.download = downloadAndroidUpdate,
  });

  final Future<AndroidRelease> Function(List<String>) loadRelease;
  final Future<void> Function(AndroidRelease, Directory, void Function(double))
  download;

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  late final _installed = _readInstalled();
  bool _checking = false;
  bool _installing = false;
  bool _downloaded = false;
  double? _progress;
  AndroidRelease? _available;
  String? _status;

  Future<({AppVersion version, List<String> abis})> _readInstalled() async {
    final data = await device.invokeMapMethod<String, dynamic>('updateInfo');
    final version = data?['version'];
    final abis = data?['abis'];
    if (version is! String || abis is! List) {
      throw const FormatException('Не удалось прочитать версию приложения.');
    }
    return (
      version: AppVersion.parse(version),
      abis: abis.whereType<String>().toList(),
    );
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _status = null;
      _available = null;
      _downloaded = false;
    });
    try {
      final installed = await _installed;
      final release = await widget.loadRelease(installed.abis);
      if (!mounted) return;
      setState(() {
        if (release.version.compareTo(installed.version) > 0) {
          _available = release;
          _status = release.apk == null
              ? 'Доступна версия ${release.version}. APK для этого устройства пока отсутствует.'
              : 'Доступна версия ${release.version}.';
        } else {
          _status = 'Обновлений нет.';
        }
      });
    } on Exception {
      if (mounted) {
        setState(
          () => _status = 'Не удалось проверить обновления. Попробуй ещё раз.',
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _open(AndroidRelease release) async {
    try {
      await device.invokeMethod<void>(
        'openUrl',
        (release.apk ?? release.page).toString(),
      );
    } on Exception {
      if (mounted) setState(() => _status = 'Не удалось открыть браузер.');
    }
  }

  Future<void> _install(AndroidRelease release) async {
    setState(() {
      _installing = true;
      _status = 'Скачиваю обновление…';
      _progress = 0;
    });
    try {
      final path = await device.invokeMethod<String>('updateDirectory');
      if (path == null) {
        throw const FileSystemException('Не удалось открыть папку загрузок.');
      }
      await widget.download(release, Directory(path), (progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (!mounted) return;
      setState(() {
        _downloaded = true;
        _status = 'Проверяю установку…';
        _progress = null;
      });
      final opened = await device.invokeMethod<bool>(
        'installUpdate',
        release.version.toString(),
      );
      if (mounted) {
        setState(
          () => _status = opened == true
              ? 'Подтверди обновление в установщике Android.'
              : 'Разреши установку для LettList в настройках Android, вернись и нажми «Установить».',
        );
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _status = error.code == 'invalid_update'
              ? 'APK не подходит для обновления LettList.'
              : 'Не удалось открыть установщик Android.',
        );
      }
    } on Exception {
      if (mounted) {
        setState(
          () => _status =
              'Не удалось скачать или проверить APK. Попробуй ещё раз.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ScrolledHeaderColumn(
      header: (scrolled) =>
          LettSubpageHeader(title: 'Обновления', scrolled: scrolled),
      body: Builder(
        builder: (context) => ListView(
          padding: EdgeInsets.fromLTRB(
            17,
            12 + HeaderInset.of(context),
            17,
            18 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            FutureBuilder(
              future: _installed,
              builder: (context, snapshot) => Text(
                snapshot.hasData
                    ? 'Установлена версия ${snapshot.data!.version}'
                    : snapshot.hasError
                    ? 'Версия приложения недоступна'
                    : 'Читаю версию приложения…',
                style: TextStyle(color: context.lt.dim),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: withHaptic(_checking || _installing ? null : _check),
              icon: const Icon(Icons.system_update_rounded),
              label: Text(_checking ? 'Проверяю…' : 'Проверить обновления'),
            ),
            if (_status case final status?) ...[
              const SizedBox(height: 12),
              Text(status),
            ],
            if (_progress case final progress?) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: progress,
                semanticsLabel: 'Загрузка обновления',
              ),
            ],
            if (_available case final release?) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: withHaptic(
                  _installing
                      ? null
                      : () => release.canInstall
                            ? _install(release)
                            : _open(release),
                ),
                icon: Icon(
                  release.canInstall
                      ? Icons.system_update_rounded
                      : Icons.open_in_new_rounded,
                ),
                label: Text(
                  release.canInstall
                      ? (_downloaded ? 'Установить' : 'Скачать и установить')
                      : (release.apk == null
                            ? 'Открыть релиз'
                            : 'Скачать APK в браузере'),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
