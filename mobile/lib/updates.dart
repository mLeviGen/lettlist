// Обновление «по воздуху», как в Lettudio и LettCups Browser: последний релиз на GitHub →
// файл под эту платформу скачивается внутри приложения (с процентами) → сверка SHA-256 с хешем,
// который GitHub публикует для каждого файла релиза → установка.
// Android: системный установщик APK. Windows: архив распаковывается поверх папки программы
// отдельным скриптом после выхода LettList, затем LettList запускается снова.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'themes.dart';
import 'ui_parts.dart';

/// Версия приложения для подписей в интерфейсе (синхронизировать с pubspec.yaml).
const String kAppVersion = '1.1.11';

const String _repo = 'mLeviGen/lettlist';

String _l(String ru, String en, String uk) => switch (LettL10n.lang) {
  'en' => en,
  'uk' => uk,
  _ => ru,
};

final class AppVersion implements Comparable<AppVersion> {
  const AppVersion._(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  factory AppVersion.parse(String value) {
    final match = RegExp(
      r'^v?(\d{1,8})\.(\d{1,8})\.(\d{1,8})$',
    ).firstMatch(value.trim());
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

enum UpdatePlatform { android, windows, other }

UpdatePlatform get currentUpdatePlatform => Platform.isAndroid
    ? UpdatePlatform.android
    : Platform.isWindows
    ? UpdatePlatform.windows
    : UpdatePlatform.other;

/// Опубликованный релиз и файл из него для этой платформы.
final class ReleaseInfo {
  const ReleaseInfo._({
    required this.version,
    required this.page,
    required this.notes,
    this.asset,
    this.assetName = '',
    this.sha256 = '',
    this.size = 0,
  });

  final AppVersion version;
  final Uri page;
  final String notes;

  /// Ссылка на файл для этой платформы; `null` — подходящего файла в релизе нет.
  final Uri? asset;
  final String assetName;

  /// SHA-256 файла из GitHub (`digest`), в нижнем регистре; пусто — GitHub его не дал.
  final String sha256;
  final int size;

  factory ReleaseInfo.fromJson(
    Map<String, dynamic> data, {
    required UpdatePlatform platform,
    List<String> abis = const [],
  }) {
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

    final assets = <Map<dynamic, dynamic>>[
      if (data['assets'] case final List list)
        for (final asset in list)
          if (asset is Map &&
              (asset['state'] == null || asset['state'] == 'uploaded') &&
              asset['name'] is String)
            asset,
    ];
    final names = [for (final a in assets) a['name'] as String];

    final name = switch (platform) {
      UpdatePlatform.android => _androidAsset(names, abis),
      UpdatePlatform.windows => names
          .where(
            (n) => RegExp(
              r'^LettList[\w.-]*[-_]Windows[-_]x64\.zip$',
              caseSensitive: false,
            ).hasMatch(n),
          )
          .firstOrNull,
      UpdatePlatform.other => null,
    };
    final asset = name == null
        ? null
        : assets.firstWhere((a) => a['name'] == name);
    final digest = '${asset?['digest'] ?? ''}'.toLowerCase();
    final notes = data['body'];
    return ReleaseInfo._(
      version: version,
      page: releaseUri(['tag', tag.trim()]),
      notes: notes is String ? notes.trim() : '',
      asset: name == null ? null : releaseUri(['download', tag.trim(), name]),
      assetName: name ?? '',
      sha256: RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest)
          ? digest.substring(7)
          : '',
      size: (asset?['size'] as num?)?.toInt() ?? 0,
    );
  }

  static String? _androidAsset(List<String> all, List<String> abis) {
    final names = all
        .where(
          (n) =>
              RegExp(r'^LettList[\w.-]*\.apk$', caseSensitive: false).hasMatch(n),
        )
        .toList();
    final abiPattern = RegExp(
      r'[-_](arm64-v8a|armeabi-v7a|x86_64|x86)(?=[-_.])',
      caseSensitive: false,
    );
    final genericPattern = RegExp(
      r'^(?:LettList\.apk|LettList[\w.-]*[-_](?:android|universal)\.apk)$',
      caseSensitive: false,
    );
    for (final abi in abis) {
      for (final name in names) {
        if (abiPattern.firstMatch(name)?[1]?.toLowerCase() == abi) return name;
      }
    }
    for (final name in names) {
      if (!abiPattern.hasMatch(name) && genericPattern.hasMatch(name)) {
        return name;
      }
    }
    return null;
  }
}

Future<Map<String, dynamic>> fetchLatestRelease() async {
  const timeout = Duration(seconds: 12);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client
        .getUrl(Uri.https('api.github.com', '/repos/$_repo/releases/latest'))
        .timeout(timeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    request.headers.set(HttpHeaders.userAgentHeader, 'LettList');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(tr('GitHub Releases недоступен.'));
    }
    final body = jsonDecode(await MobileLibrary.readBody(response));
    if (body is! Map<String, dynamic>) {
      throw FormatException(tr('GitHub вернул некорректный релиз.'));
    }
    return body;
  } finally {
    client.close(force: true);
  }
}

enum UpdateState { idle, checking, available, downloading, installing, error }

/// Проверка и установка обновлений внутри приложения. Один на приложение
/// ([updater]); экраны слушают его.
class Updater extends ChangeNotifier {
  Updater({
    this.fetch = fetchLatestRelease,
    UpdatePlatform? platform,
  }) : platform = platform ?? currentUpdatePlatform;

  final Future<Map<String, dynamic>> Function() fetch;
  final UpdatePlatform platform;

  UpdateState state = UpdateState.idle;
  ReleaseInfo? release;

  /// Опубликованный релиз установленной версии (если последняя проверка
  /// показала, что она и есть последняя) — для «Что нового» в этой версии.
  ReleaseInfo? current;
  AppVersion? installed;
  double progress = 0;
  String error = '';

  /// Последняя проверка прошла успешно (для подписи «Последняя версия»).
  bool lastCheckOk = false;

  File? _settingsFile;
  Map<String, dynamic> _settings = {};
  Future<void> Function()? _beforeRestart;
  Timer? _first;
  Timer? _hourly;
  /// Android: ушли в настройки за разрешением на установку — продолжить при возврате.
  bool _awaitingPermission = false;
  List<String> _abis = const [];
  Future<void>? _installedRead;

  bool get supported => platform != UpdatePlatform.other;

  bool get autoCheck => _settings['auto'] as bool? ?? true;
  set autoCheck(bool value) {
    _settings['auto'] = value;
    unawaited(_saveSettings());
    notifyListeners();
  }

  /// Эту версию на главном экране больше не показывать («Позже»).
  String get skipped => _settings['skip'] as String? ?? '';

  /// Карточка обновления на главном экране.
  bool get showBanner => switch (state) {
    UpdateState.available => '${release?.version}' != skipped,
    UpdateState.downloading || UpdateState.installing => true,
    UpdateState.error => release != null && _installAttempted,
    _ => false,
  };
  bool _installAttempted = false;

  /// Новую версию можно поставить прямо из приложения (а не только скачать в браузере).
  bool get canInstallInApp {
    final r = release;
    if (r == null || r.asset == null) return false;
    if (platform == UpdatePlatform.android) return true;
    if (platform == UpdatePlatform.windows) return _windowsInstallDir() != null;
    return false;
  }

  /// Автопроверка: через ~20 с после запуска, потом раз в час и при возврате в приложение;
  /// сама проверка — не чаще раза в 6 ч после удачной (как в Lettudio).
  Future<void> start({
    required String storage,
    Future<void> Function()? beforeRestart,
  }) async {
    if (!supported) return;
    _beforeRestart = beforeRestart;
    _settingsFile = File('$storage${Platform.pathSeparator}update_settings.json');
    try {
      final data = jsonDecode(await _settingsFile!.readAsString());
      if (data is Map<String, dynamic>) _settings = data;
    } on Exception {
      // Нет файла или он повреждён — настройки по умолчанию.
    }
    try {
      await _readInstalled();
    } on Exception {
      _installedRead = null; // повторим при проверке
    }
    if (platform == UpdatePlatform.android) unawaited(_cleanAndroidDownloads());
    _first = Timer(const Duration(seconds: 20), () => unawaited(_autoCheck()));
    _hourly = Timer.periodic(
      const Duration(hours: 1),
      (_) => unawaited(_autoCheck()),
    );
    notifyListeners();
  }

  void onResume() {
    if (_awaitingPermission) {
      unawaited(resumePendingInstall());
    } else {
      unawaited(_autoCheck());
    }
  }

  Future<void> _autoCheck() async {
    if (_settingsFile == null ||
        !autoCheck ||
        state == UpdateState.checking ||
        state == UpdateState.downloading ||
        state == UpdateState.installing) {
      return;
    }
    final last = _settings['lastOk'] as int? ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < const Duration(hours: 6).inMilliseconds) return;
    await check();
  }

  Future<void> _readInstalled() => _installedRead ??= () async {
    if (platform == UpdatePlatform.android) {
      final data = await device.invokeMapMethod<String, dynamic>('updateInfo');
      final version = data?['version'];
      final abis = data?['abis'];
      if (version is! String || abis is! List) {
        throw FormatException(tr('Не удалось прочитать версию приложения.'));
      }
      installed = AppVersion.parse(version);
      _abis = abis.whereType<String>().toList();
    } else {
      installed = AppVersion.parse(kAppVersion);
    }
  }();

  /// Проверить сейчас (кнопка). Возвращает найденное обновление.
  Future<ReleaseInfo?> check() async {
    if (state == UpdateState.checking ||
        state == UpdateState.downloading ||
        state == UpdateState.installing) {
      return release;
    }
    state = UpdateState.checking;
    error = '';
    _installAttempted = false;
    notifyListeners();
    try {
      try {
        await _readInstalled();
      } on Exception {
        _installedRead = null;
        rethrow;
      }
      final latest = ReleaseInfo.fromJson(
        await fetch(),
        platform: platform,
        abis: _abis,
      );
      final newer = latest.version.compareTo(installed!) > 0;
      release = newer ? latest : null;
      if (latest.version.compareTo(installed!) == 0) current = latest;
      lastCheckOk = true;
      _settings['lastOk'] = DateTime.now().millisecondsSinceEpoch;
      unawaited(_saveSettings());
      state = newer ? UpdateState.available : UpdateState.idle;
    } on Exception {
      lastCheckOk = false;
      error = _l(
        'Не удалось проверить обновления. Проверь интернет и попробуй ещё раз.',
        'Could not check for updates. Check your connection and try again.',
        'Не вдалося перевірити оновлення. Перевір інтернет і спробуй ще раз.',
      );
      state = UpdateState.error;
    }
    notifyListeners();
    return release;
  }

  void skip() {
    final r = release;
    if (r == null) return;
    _settings['skip'] = '${r.version}';
    if (state == UpdateState.error) {
      // «Позже» после неудачной установки: карточка уходит до новой версии.
      state = UpdateState.available;
      error = '';
    }
    unawaited(_saveSettings());
    notifyListeners();
  }

  /// Скачать (с процентами), сверить SHA-256 и поставить. Не бросает: ошибка — в [error].
  /// Если поставить из приложения нельзя — открывает файл релиза в браузере.
  Future<void> install() async {
    final r = release;
    if (r == null ||
        state == UpdateState.downloading ||
        state == UpdateState.installing) {
      return;
    }
    if (!canInstallInApp) {
      await openInBrowser(r.asset ?? r.page);
      return;
    }
    _installAttempted = true;
    state = UpdateState.downloading;
    progress = 0;
    error = '';
    notifyListeners();
    try {
      if (platform == UpdatePlatform.android) {
        final path = await device.invokeMethod<String>('updateDirectory');
        if (path == null) throw const FileSystemException('updates');
        final dir = Directory(path);
        if (await dir.exists()) await dir.delete(recursive: true);
        await dir.create(recursive: true);
        await _download(r, File('${dir.path}/LettList-update.apk'));
        state = UpdateState.installing;
        await resumePendingInstall();
      } else {
        final work = await Directory.systemTemp.createTemp('lettlist-update-');
        final zip = File('${work.path}${Platform.pathSeparator}${r.assetName}');
        try {
          await _download(r, zip);
        } on Exception {
          try {
            await work.delete(recursive: true);
          } on FileSystemException {
            // Временная папка удалится системой.
          }
          rethrow;
        }
        state = UpdateState.installing;
        notifyListeners();
        await _restartIntoWindowsUpdate(r, zip, work);
      }
    } on Exception catch (e) {
      state = UpdateState.error;
      error = e is _UpdateError
          ? e.message
          : _l(
              'Не удалось скачать обновление. Попробуй ещё раз.',
              'Could not download the update. Try again.',
              'Не вдалося завантажити оновлення. Спробуй ще раз.',
            );
      notifyListeners();
    }
  }

  Future<void> _download(ReleaseInfo r, File file) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'LettList';
    try {
      final request = await client
          .getUrl(r.asset!)
          .timeout(const Duration(seconds: 30));
      request.maxRedirects = 5;
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      final host = response.redirects.isEmpty
          ? r.asset!.host
          : response.redirects.last.location.host;
      if (host != 'github.com' && !host.endsWith('.githubusercontent.com')) {
        throw _UpdateError(
          _l(
            'Ссылка на обновление ведёт не на GitHub.',
            'The update link does not point to GitHub.',
            'Посилання на оновлення веде не на GitHub.',
          ),
        );
      }
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final total = response.contentLength > 0 ? response.contentLength : r.size;
      final sink = file.openWrite();
      final digestSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestSink);
      var got = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 60),
        )) {
          sink.add(chunk);
          hasher.add(chunk);
          got += chunk.length;
          if (total > 0) {
            final p = (got / total).clamp(0.0, 1.0);
            if (p - progress >= 0.01 || p >= 1) {
              progress = p;
              notifyListeners();
            }
          }
        }
      } finally {
        await sink.close();
      }
      hasher.close();
      final broken = (r.size > 0 && got != r.size) ||
          (r.sha256.isNotEmpty && digestSink.value.toString() != r.sha256);
      if (broken) {
        await file.delete();
        throw _UpdateError(
          _l(
            'Файл обновления повреждён (не совпала контрольная сумма). Попробуй ещё раз.',
            'The update file is damaged (checksum mismatch). Try again.',
            'Файл оновлення пошкоджено (не збіглася контрольна сума). Спробуй ще раз.',
          ),
        );
      }
    } finally {
      client.close(force: true);
    }
  }

  /// Android: если ещё нет разрешения ставить приложения из LettList — открыть его;
  /// после возврата в приложение установка продолжится сама ([onResume]).
  Future<void> resumePendingInstall() async {
    if (platform != UpdatePlatform.android ||
        state != UpdateState.installing) {
      return;
    }
    _awaitingPermission = false;
    notifyListeners();
    try {
      final allowed =
          await device.invokeMethod<bool>('canInstallUpdates') ?? true;
      if (!allowed) {
        _awaitingPermission = true;
        error = _l(
          'Разреши установку из LettList и вернись — установка продолжится.',
          'Allow installs from LettList and come back — the install will continue.',
          'Дозволь встановлення з LettList і повернись — встановлення продовжиться.',
        );
        notifyListeners();
        await device.invokeMethod<void>('openInstallSettings');
        return;
      }
      error = '';
      // Установщик открыт; если его закрыть, кнопка «Установить» откроет его снова.
      await device.invokeMethod<void>('installUpdate', '${release?.version}');
    } on Exception {
      state = UpdateState.error;
      error = _l(
        'Не удалось открыть установку. Попробуй ещё раз.',
        'Could not open the installer. Try again.',
        'Не вдалося відкрити встановлення. Спробуй ще раз.',
      );
    }
    notifyListeners();
  }

  Future<void> _cleanAndroidDownloads() async {
    try {
      final path = await device.invokeMethod<String>('updateDirectory');
      if (path != null && await Directory(path).exists()) {
        await Directory(path).delete(recursive: true);
      }
    } on Exception {
      // Старый APK просто останется в кэше до следующего раза.
    }
  }

  /// Папка программы на Windows, если её можно обновить на месте.
  String? _windowsInstallDir() {
    if (!kReleaseMode || !Platform.isWindows) return null;
    final exe = File(Platform.resolvedExecutable);
    final dir = exe.parent.path;
    final sep = Platform.pathSeparator;
    if (!File('$dir${sep}data${sep}app.so').existsSync()) return null;
    try {
      final probe = File('$dir$sep.lettlist-write-test')..writeAsStringSync('');
      probe.deleteSync();
      return dir;
    } on FileSystemException {
      return null; // например, Program Files без прав администратора
    }
  }

  Future<void> _restartIntoWindowsUpdate(
    ReleaseInfo r,
    File zip,
    Directory work,
  ) async {
    final dir = _windowsInstallDir();
    if (dir == null) {
      throw _UpdateError(
        _l(
          'Папка программы недоступна для записи.',
          'The app folder is not writable.',
          'Папка програми недоступна для запису.',
        ),
      );
    }
    await _beforeRestart?.call();
    // -EncodedCommand ждёт UTF-16LE в base64.
    final utf16 = <int>[
      for (final unit in _windowsUpdateScript.codeUnits) ...[
        unit & 0xff,
        unit >> 8,
      ],
    ];
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    // Не ProcessStartMode.detached: без консоли powershell.exe на свежих
    // Windows 11 сразу выходит, не выполнив скрипт, — LettList закрывался и не
    // запускался снова. В обычном режиме Dart даёт ему скрытую консоль, а выход
    // LettList скрипт переживает.
    final script = await Process.start(
      '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-EncodedCommand',
        base64.encode(utf16),
      ],
      environment: {
        'LETTLIST_PID': '$pid',
        'LETTLIST_DIR': dir,
        'LETTLIST_EXE': File(Platform.resolvedExecutable).uri.pathSegments.last,
        'LETTLIST_ZIP': zip.path,
        'LETTLIST_WORK': work.path,
        'LETTLIST_SHA256': r.sha256.toUpperCase(),
        'LETTLIST_FAILED': _l(
          'Не удалось установить обновление LettList. Запущена прежняя версия.',
          'Could not install the LettList update. The previous version was started.',
          'Не вдалося встановити оновлення LettList. Запущено попередню версію.',
        ),
      },
    );
    unawaited(script.stdin.close().catchError((Object _) {}));
    unawaited(script.stderr.drain<void>().catchError((Object _) {}));
    // Закрываемся, только когда скрипт действительно работает.
    final started = await script.stdout
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .any((line) => line.trim() == _windowsScriptReady)
        .timeout(const Duration(seconds: 30), onTimeout: () => false);
    if (!started) {
      script.kill();
      try {
        await work.delete(recursive: true);
      } on FileSystemException {
        // Временная папка удалится системой.
      }
      throw _UpdateError(
        _l(
          'Не удалось запустить установку обновления. Попробуй ещё раз.',
          'Could not start the update install. Try again.',
          'Не вдалося запустити встановлення оновлення. Спробуй ще раз.',
        ),
      );
    }
    await device.invokeMethod<void>('windowExit');
  }

  Future<void> openInBrowser(Uri uri) async {
    try {
      await device.invokeMethod<void>('openUrl', uri.toString());
    } on Exception {
      error = tr('Не удалось открыть браузер.');
      notifyListeners();
    }
  }

  Future<void> _saveSettings() async {
    try {
      await _settingsFile?.writeAsString(jsonEncode(_settings));
    } on FileSystemException {
      // Настройка просто не сохранится между запусками.
    }
  }

  @override
  void dispose() {
    _first?.cancel();
    _hourly?.cancel();
    super.dispose();
  }
}

final class _UpdateError implements Exception {
  const _UpdateError(this.message);
  final String message;
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// Общий экземпляр: запускается в main, экраны слушают его.
final Updater updater = Updater();

/// Строка, которой скрипт сообщает, что запустился и ждёт выхода LettList.
const String _windowsScriptReady = 'lettlist-update-ready';

/// Ждёт выхода LettList, сверяет SHA-256 архива, копирует новые файлы поверх папки
/// программы (заменённые сохраняет и при ошибке возвращает) и запускает LettList.
/// Данные пользователя лежат в другой папке и не затрагиваются.
const String _windowsUpdateScript = r'''
$ErrorActionPreference = 'Stop'
$dir = $env:LETTLIST_DIR
$work = $env:LETTLIST_WORK
$zip = $env:LETTLIST_ZIP
$exe = Join-Path $dir $env:LETTLIST_EXE
$new = Join-Path $work 'new'
$bak = Join-Path $work 'backup'
$copied = $false
function Copy-Tree($from, $to) {
  $root = (Resolve-Path -LiteralPath $from).ProviderPath.TrimEnd('\')
  foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -File) {
    $target = Join-Path $to $f.FullName.Substring($root.Length + 1)
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
    Copy-Item -LiteralPath $f.FullName -Destination $target -Force
  }
}
try {
  $parent = Get-Process -Id ([int]$env:LETTLIST_PID) -ErrorAction SilentlyContinue
  [Console]::Out.WriteLine('lettlist-update-ready')
  [Console]::Out.Flush()
  if ($parent -and -not $parent.WaitForExit(30000)) { throw 'LettList is still running.' }
  Start-Sleep -Milliseconds 300
  if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $env:LETTLIST_SHA256 -and $env:LETTLIST_SHA256) { throw 'Invalid update hash.' }
  Expand-Archive -LiteralPath $zip -DestinationPath $new -Force
  $root = (Resolve-Path -LiteralPath $new).ProviderPath.TrimEnd('\')
  if (-not (Test-Path -LiteralPath (Join-Path $root $env:LETTLIST_EXE))) { throw 'Update has no executable.' }
  foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -File) {
    $rel = $f.FullName.Substring($root.Length + 1)
    $old = Join-Path $dir $rel
    if (Test-Path -LiteralPath $old) {
      $saved = Join-Path $bak $rel
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $saved) | Out-Null
      Copy-Item -LiteralPath $old -Destination $saved -Force
    }
  }
  $copied = $true
  Copy-Tree $root $dir
  Start-Process -FilePath $exe -WorkingDirectory $dir
} catch {
  if ($copied -and (Test-Path -LiteralPath $bak)) {
    try { Copy-Tree $bak $dir } catch { }
  }
  try { Start-Process -FilePath $exe -WorkingDirectory $dir } catch { }
  Add-Type -AssemblyName System.Windows.Forms
  [void][Windows.Forms.MessageBox]::Show($env:LETTLIST_FAILED, 'LettList')
} finally {
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
''';

// ───────────────────────────── Интерфейс ─────────────────────────────

/// Пункты из текста релиза: строки «- …» / «* …» без markdown-разметки;
/// заголовки и пустые строки пропускаются (как в Lettudio).
List<String> releaseNoteBullets(String notes) => [
  for (final line in notes.split(RegExp(r'\r?\n')))
    if (RegExp(r'^\s*[-*]\s+\S').hasMatch(line))
      line
          .replaceFirst(RegExp(r'^\s*[-*]\s+'), '')
          .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1)!)
          .replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1)!)
          .trim(),
];

class _NoteBullets extends StatelessWidget {
  const _NoteBullets(this.items);

  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return Material(
      color: lt.surface,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 8, right: 10),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: lt.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        item,
                        style: TextStyle(color: lt.ink, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Подпись к пункту «Обновления» в меню: новая версия или текущая.
String updatesMenuSubtitle(Updater u) => u.state == UpdateState.available
    ? _availableText(u)
    : 'LettList ${u.installed ?? kAppVersion}';

String _availableText(Updater u) => _l(
  'Доступна версия ${u.release!.version}',
  'Version ${u.release!.version} available',
  'Доступна версія ${u.release!.version}',
);

/// Кнопка-состояние: «Проверить» / «Обновить до X» / «Загрузка N%» / «Установить».
class UpdateButton extends StatelessWidget {
  const UpdateButton({required this.updater, super.key});

  final Updater updater;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      final u = updater;
      switch (u.state) {
        case UpdateState.checking:
          return const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          );
        case UpdateState.downloading:
          return SizedBox(
            width: 140,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _l(
                    'Загрузка ${(u.progress * 100).round()}%',
                    'Downloading ${(u.progress * 100).round()}%',
                    'Завантаження ${(u.progress * 100).round()}%',
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: u.progress,
                  minHeight: 3,
                  borderRadius: BorderRadius.circular(2),
                ),
              ],
            ),
          );
        case UpdateState.installing:
          return u.platform == UpdatePlatform.android
              ? FilledButton(
                  onPressed: u.resumePendingInstall,
                  child: Text(_l('Установить', 'Install', 'Встановити')),
                )
              : Text(
                  _l('Перезапуск…', 'Restarting…', 'Перезапуск…'),
                  style: TextStyle(color: context.lt.dim),
                );
        case UpdateState.available:
          final version = '${u.release!.version}';
          return FilledButton.icon(
            onPressed: u.install,
            icon: Icon(
              u.canInstallInApp
                  ? Icons.system_update_rounded
                  : Icons.open_in_new_rounded,
              size: 18,
            ),
            label: Text(
              u.canInstallInApp
                  ? _l(
                      'Обновить до $version',
                      'Update to $version',
                      'Оновити до $version',
                    )
                  : u.release!.asset != null
                  ? _l(
                      'Скачать $version',
                      'Download $version',
                      'Завантажити $version',
                    )
                  : tr('Открыть релиз'),
            ),
          );
        case UpdateState.error when u.release != null && u.canInstallInApp:
          return TextButton(
            onPressed: u.install,
            child: Text(_l('Ещё раз', 'Retry', 'Ще раз')),
          );
        case _:
          return TextButton(
            onPressed: u.check,
            child: Text(_l('Проверить', 'Check', 'Перевірити')),
          );
      }
    },
  );
}

bool _wide(UpdateState s) =>
    s == UpdateState.available ||
    s == UpdateState.downloading ||
    s == UpdateState.installing;

/// Блок обновлений, как в Lettudio: версия и кнопка-состояние,
/// автопроверка, «Что нового».
class UpdateSection extends StatelessWidget {
  const UpdateSection({required this.updater, super.key});

  final Updater updater;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    Widget divider() => Divider(
      height: 1,
      thickness: 1,
      indent: 16,
      endIndent: 16,
      color: lt.edge.withValues(alpha: 0.45),
    );
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final u = updater;
        final notes = u.release == null
            ? const <String>[]
            : releaseNoteBullets(u.release!.notes);
        final currentNotes = u.release != null || u.current == null
            ? const <String>[]
            : releaseNoteBullets(u.current!.notes);
        // Подпись — только когда есть что сказать.
        final String? status = u.error.isNotEmpty
            ? u.error
            : u.state == UpdateState.available
            ? _availableText(u)
            : u.state == UpdateState.checking
            ? tr('Проверяю…')
            : u.lastCheckOk && u.release == null
            ? _l(
                'Установлена последняя версия',
                'You have the latest version',
                'Встановлено останню версію',
              )
            : null;
        final wide = _wide(u.state);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: lt.surface,
              borderRadius: BorderRadius.circular(28),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  ListTile(
                    minTileHeight: 64,
                    leading: Icon(
                      Icons.info_outline_rounded,
                      size: 22,
                      color: lt.dim,
                    ),
                    title: Text('LettList ${u.installed ?? kAppVersion}'),
                    subtitle: status == null && !wide
                        ? null
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (status != null)
                                Text(
                                  status,
                                  style: TextStyle(
                                    color: u.state == UpdateState.error
                                        ? lt.error
                                        : lt.dim,
                                    fontSize: 13,
                                  ),
                                ),
                              if (wide)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 10,
                                    bottom: 6,
                                  ),
                                  child: UpdateButton(updater: u),
                                ),
                            ],
                          ),
                    trailing: wide ? null : UpdateButton(updater: u),
                  ),
                  divider(),
                  SwitchListTile(
                    secondary: Icon(
                      Icons.autorenew_rounded,
                      size: 22,
                      color: lt.dim,
                    ),
                    title: Text(
                      _l(
                        'Проверять автоматически',
                        'Check automatically',
                        'Перевіряти автоматично',
                      ),
                    ),
                    subtitle: Text(
                      _l(
                        'При запуске и раз в несколько часов',
                        'On launch and every few hours',
                        'Під час запуску й раз на кілька годин',
                      ),
                      style: TextStyle(color: lt.dim, fontSize: 13),
                    ),
                    value: u.autoCheck,
                    onChanged: (v) => u.autoCheck = v,
                  ),
                  divider(),
                  ListTile(
                    leading: Icon(
                      Icons.open_in_new_rounded,
                      size: 22,
                      color: lt.dim,
                    ),
                    title: Text(
                      _l(
                        'Все версии на GitHub',
                        'All releases on GitHub',
                        'Усі версії на GitHub',
                      ),
                    ),
                    onTap: () => u.openInBrowser(
                      u.release?.page ??
                          Uri.https('github.com', '/$_repo/releases'),
                    ),
                  ),
                ],
              ),
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 18),
              LettSectionLabel(
                _l(
                  'Что нового в ${u.release!.version}',
                  'What’s new in ${u.release!.version}',
                  'Що нового в ${u.release!.version}',
                ),
              ),
              _NoteBullets(notes),
            ],
            if (currentNotes.isNotEmpty) ...[
              const SizedBox(height: 18),
              LettSectionLabel(
                _l(
                  'Что нового в ${u.current!.version}',
                  'What’s new in ${u.current!.version}',
                  'Що нового в ${u.current!.version}',
                ),
              ),
              _NoteBullets(currentNotes),
            ],
          ],
        );
      },
    );
  }
}

class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key, this.source});

  /// Для тестов; по умолчанию — общий [updater].
  final Updater? source;

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  Updater get _u => widget.source ?? updater;

  @override
  void initState() {
    super.initState();
    // Открыли экран — сразу узнать, есть ли новая версия (если ещё не знаем).
    // После первого кадра: check() сразу уведомляет слушателей, а во время
    // сборки дерева это запрещено.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_u.supported && _u.state == UpdateState.idle && !_u.lastCheckOk) {
        unawaited(_u.check());
      }
    });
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
          children: [UpdateSection(updater: _u)],
        ),
      ),
    ),
  );
}

/// Карточка на главном экране, когда вышла новая версия (как в Lettudio).
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, this.source, this.onOpen});

  /// Для тестов; по умолчанию — общий [updater].
  final Updater? source;

  /// Открыть экран обновлений (по нажатию на карточку).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final u = source ?? updater;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        if (!u.showBanner) return const SizedBox.shrink();
        final lt = context.lt;
        final title = switch (u.state) {
          UpdateState.error => _l(
            'Обновление не удалось',
            'Update failed',
            'Оновлення не вдалося',
          ),
          UpdateState.installing => _l(
            'Обновление скачано',
            'Update downloaded',
            'Оновлення завантажено',
          ),
          UpdateState.downloading => _l(
            'Загрузка ${(u.progress * 100).round()}%',
            'Downloading ${(u.progress * 100).round()}%',
            'Завантаження ${(u.progress * 100).round()}%',
          ),
          _ => _availableText(u),
        };
        return Material(
          color: lt.surface,
          elevation: 6,
          shadowColor: Colors.black54,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              child: Row(
                children: [
                  Icon(Icons.system_update_rounded, color: lt.accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: lt.ink,
                          ),
                        ),
                        if (u.error.isNotEmpty)
                          Text(
                            u.error,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: lt.dim),
                          ),
                        if (u.state == UpdateState.downloading) ...[
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: u.progress,
                            minHeight: 3,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (u.state == UpdateState.available)
                    TextButton(
                      onPressed: u.skip,
                      child: Text(
                        _l('Позже', 'Later', 'Пізніше'),
                        style: TextStyle(color: lt.dim),
                      ),
                    ),
                  if (u.state == UpdateState.available)
                    FilledButton(
                      onPressed: u.install,
                      child: Text(_l('Обновить', 'Update', 'Оновити')),
                    )
                  else if (u.state != UpdateState.downloading)
                    UpdateButton(updater: u),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// ПК: карточка «Доступна версия …» вверху очереди, как на Главной в Lettudio.
/// Пока обновление качается и ставится, её заменяет [UpdateTitlePill].
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key, this.source});

  /// Для тестов; по умолчанию — общий [updater].
  final Updater? source;

  @override
  Widget build(BuildContext context) {
    final u = source ?? updater;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final release = u.release;
        if (!u.showBanner ||
            release == null ||
            u.state == UpdateState.downloading ||
            u.state == UpdateState.installing) {
          return const SizedBox.shrink();
        }
        final lt = context.lt;
        final title = Row(
          children: [
            Icon(Icons.system_update_rounded, color: lt.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(_availableText(u), style: TextStyle(color: lt.ink)),
            ),
          ],
        );
        final buttons = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: u.skip,
              child: Text(_l('Позже', 'Later', 'Пізніше')),
            ),
            const SizedBox(width: 4),
            FilledButton(
              onPressed: u.install,
              child: Text(
                u.canInstallInApp
                    ? _l(
                        'Установить обновление',
                        'Install update',
                        'Встановити оновлення',
                      )
                    : release.asset != null
                    ? _l('Скачать', 'Download', 'Завантажити')
                    : tr('Открыть релиз'),
              ),
            ),
          ],
        );
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 12),
          child: Material(
            color: lt.surface,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: LayoutBuilder(
                builder: (context, box) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (box.maxWidth >= 560)
                      Row(
                        children: [
                          Expanded(child: title),
                          const SizedBox(width: 12),
                          buttons,
                        ],
                      )
                    else ...[
                      title,
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerRight, child: buttons),
                    ],
                    if (u.error.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        u.error,
                        style: TextStyle(color: lt.dim, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// ПК: загрузка и установка — маленькой капсулой рядом с названием окна
/// (как в Lettudio).
class UpdateTitlePill extends StatelessWidget {
  const UpdateTitlePill({super.key, this.source});

  /// Для тестов; по умолчанию — общий [updater].
  final Updater? source;

  @override
  Widget build(BuildContext context) {
    final u = source ?? updater;
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: u,
        builder: (context, _) {
          final installing = u.state == UpdateState.installing;
          final visible = installing || u.state == UpdateState.downloading;
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.centerLeft,
              children: [...previous, ?current],
            ),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(-0.15, 0),
                  end: Offset.zero,
                ).animate(a),
                child: child,
              ),
            ),
            child: visible
                ? _pill(context.lt, u, installing)
                : const SizedBox.shrink(key: ValueKey('no-update')),
          );
        },
      ),
    );
  }

  Widget _pill(LettTheme lt, Updater u, bool installing) {
    final version = '${u.release?.version ?? ''}';
    final percent = (u.progress * 100).round();
    return Container(
      key: const ValueKey('update-pill'),
      height: 24,
      padding: const EdgeInsets.fromLTRB(7, 0, 10, 0),
      decoration: ShapeDecoration(
        color: lt.accent.withValues(alpha: 0.12),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 11,
            child: CircularProgressIndicator(
              value: installing ? null : u.progress,
              strokeWidth: 1.6,
              color: lt.accent,
              backgroundColor: lt.accent.withValues(alpha: 0.2),
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              installing
                  ? _l('Установка…', 'Installing…', 'Встановлення…')
                  : _l(
                      'Обновление $version · $percent%',
                      'Update $version · $percent%',
                      'Оновлення $version · $percent%',
                    ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: lt.ink.withValues(alpha: 0.8),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
