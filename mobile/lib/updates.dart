import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'themes.dart';
import 'ui_parts.dart';

final class AppVersion implements Comparable<AppVersion> {
  const AppVersion._(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  factory AppVersion.parse(String value) {
    final match = RegExp(r'^v?(\d{1,8})\.(\d{1,8})\.(\d{1,8})$')
        .firstMatch(value.trim());
    if (match == null) throw FormatException(tr('Неверный номер версии.'));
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

final class AndroidRelease {
  const AndroidRelease._(this.version, this.page, this.apk);

  final AppVersion version;
  final Uri page;
  final Uri? apk;

  factory AndroidRelease.fromJson(
    Map<String, dynamic> data,
    List<String> abis,
  ) {
    final tag = data['tag_name'];
    if (tag is! String || data['draft'] == true || data['prerelease'] == true) {
      throw FormatException(tr('Не удалось прочитать опубликованный релиз.'));
    }

    final version = AppVersion.parse(tag);
    final path = ['mLeviGen', 'lettlist', 'releases'];
    Uri releaseUri(List<String> tail) => Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: [...path, ...tail],
    );

    final assets = data['assets'];
    final namePattern = RegExp(r'^LettList[\w.-]*\.apk$', caseSensitive: false);
    final names = <String>[
      if (assets is List)
        for (final asset in assets)
          if (asset is Map &&
              asset['state'] == 'uploaded' &&
              asset['name'] is String &&
              namePattern.hasMatch(asset['name'] as String))
            asset['name'] as String,
    ];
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
    return AndroidRelease._(
      version,
      releaseUri(['tag', tag.trim()]),
      apk == null ? null : releaseUri(['download', tag.trim(), apk]),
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
            '/repos/mLeviGen/lettlist/releases/latest',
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
      throw HttpException(tr('GitHub Releases недоступен.'));
    }
    final body = jsonDecode(await MobileLibrary.readBody(response));
    if (body is! Map<String, dynamic>) {
      throw FormatException(tr('GitHub вернул некорректный релиз.'));
    }
    return AndroidRelease.fromJson(body, abis);
  } finally {
    client.close(force: true);
  }
}

class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key, this.loadRelease = fetchAndroidRelease});

  final Future<AndroidRelease> Function(List<String>) loadRelease;

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  late final _installed = _readInstalled();
  bool _checking = false;
  AndroidRelease? _available;
  String? _status;

  Future<({AppVersion version, List<String> abis})> _readInstalled() async {
    final data = await device.invokeMapMethod<String, dynamic>('updateInfo');
    final version = data?['version'];
    final abis = data?['abis'];
    if (version is! String || abis is! List) {
      throw FormatException(tr('Не удалось прочитать версию приложения.'));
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
    });
    try {
      final installed = await _installed;
      final release = await widget.loadRelease(installed.abis);
      if (!mounted) return;
      setState(() {
        if (release.version.compareTo(installed.version) > 0) {
          _available = release;
          _status = trAvailableVersion(
            release.version.toString(),
            hasApk: release.apk != null,
          );
        } else {
          _status = tr('Обновлений нет.');
        }
      });
    } on Exception {
      if (mounted) {
        setState(
          () => _status = tr(
            'Не удалось проверить обновления. Попробуй ещё раз.',
          ),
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
      if (mounted) setState(() => _status = tr('Не удалось открыть браузер.'));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ScrolledHeaderColumn(
      header: (scrolled) =>
          LettSubpageHeader(title: tr('Обновления'), scrolled: scrolled),
      body: Builder(
        builder: (context) => ListView(
          padding: EdgeInsets.fromLTRB(
            kPageGutter,
            12 + HeaderInset.of(context),
            kPageGutter,
            18 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            FutureBuilder(
              future: _installed,
              builder: (context, snapshot) => Text(
                snapshot.hasData
                    ? trInstalledVersion('${snapshot.data!.version}')
                    : snapshot.hasError
                    ? tr('Версия приложения недоступна')
                    : tr('Читаю версию приложения…'),
                style: TextStyle(color: context.lt.dim),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _checking ? null : _check,
              icon: const Icon(Icons.system_update_rounded),
              label: Text(
                _checking ? tr('Проверяю…') : tr('Проверить обновления'),
              ),
            ),
            if (_status case final status?) ...[
              const SizedBox(height: 12),
              Text(status),
            ],
            if (_available case final release?) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _open(release),
                icon: Icon(
                  release.apk == null
                      ? Icons.open_in_new_rounded
                      : Icons.download_rounded,
                ),
                label: Text(
                  release.apk == null
                      ? tr('Открыть релиз')
                      : tr('Скачать APK'),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
