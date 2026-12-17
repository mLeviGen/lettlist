import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'local_images.dart';
import 'themes.dart';

class PosterCache {
  PosterCache._();

  static const int _maxRamEntries = 12;
  static const int _maxConcurrent = 6;
  static const int _maxBytes = 8 * 1024 * 1024;
  static const Duration _timeout = Duration(seconds: 10);

  static Directory? _dir;
  static final Map<String, Uint8List> _ram = <String, Uint8List>{};
  static final Set<String> _diskKnown = <String>{};
  static final Map<String, Future<Uint8List?>> _inflight =
      <String, Future<Uint8List?>>{};
  static final Map<String, Future<File?>> _inflightFiles =
      <String, Future<File?>>{};
  static final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  static int _activeFetches = 0;
  static final HttpClient _client = HttpClient()..connectionTimeout = _timeout;

  static void configure(Directory cacheDir) {
    if (_dir?.path != cacheDir.path) {
      _diskKnown.clear();
    }
    _dir = cacheDir;
  }

  static void clearRam() {
    _ram.clear();
  }

  static File? cachedFileSync(String url) {
    final dir = _dir;
    if (dir == null) return null;
    final normalized = url.trim();
    if (!_isValidUrl(normalized) || !_diskKnown.contains(normalized)) {
      return null;
    }
    return File('${dir.path}/${_hashUrl(normalized)}.img');
  }

  static Future<File?> fetchFile(String url) {
    final dir = _dir;
    final normalized = url.trim();
    if (dir == null || !_isValidUrl(normalized)) {
      return Future<File?>.value(null);
    }
    if (_diskKnown.contains(normalized)) {
      return Future<File?>.value(File('${dir.path}/${_hashUrl(normalized)}.img'));
    }
    final active = _inflightFiles[normalized];
    if (active != null) return active;

    final future = _loadFile(dir, normalized);
    _inflightFiles[normalized] = future;
    future.whenComplete(() {
      if (identical(_inflightFiles[normalized], future)) {
        _inflightFiles.remove(normalized);
      }
    });
    return future;
  }

  static Future<File?> _loadFile(Directory dir, String url) async {
    final hash = _hashUrl(url);
    final target = File('${dir.path}/$hash.img');
    try {
      if (await target.exists() && await target.length() > 0) {
        _diskKnown.add(url);
        return target;
      }
    } catch (_) {
      // Fall through to network fetch if disk stat fails.
    }

    final bytes = await _downloadBytes(url);
    if (bytes == null || bytes.isEmpty) return null;
    try {
      await dir.create(recursive: true);
      final temp = File(
        '${dir.path}/$hash.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(target.path);
      _diskKnown.add(url);
      return target;
    } catch (_) {
      _storeRam(url, bytes);
      return null;
    }
  }

  static Future<void> _acquireSlot() async {
    if (_activeFetches < _maxConcurrent) {
      _activeFetches++;
      return;
    }
    final gate = Completer<void>();
    _waiters.addLast(gate);
    await gate.future;
  }

  static void _releaseSlot() {
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete();
      return;
    }
    if (_activeFetches > 0) _activeFetches--;
  }

  static bool _isValidUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static String _hashUrl(String url) {
    final bytes = utf8.encode(url);
    var h1 = 0x811c9dc5;
    var h2 = 0x050c5d1f;
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      h1 ^= b;
      h1 = (h1 * 0x01000193) & 0xffffffff;
      h2 ^= (b ^ ((i * 31) & 0xff));
      h2 = (h2 * 0x01000193) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static void _storeRam(String url, Uint8List bytes) {
    if (_ram.containsKey(url)) return;
    if (_ram.length >= _maxRamEntries) {
      _ram.remove(_ram.keys.first);
    }
    _ram[url] = bytes;
  }

  static Uint8List? peek(String url) {
    final normalized = url.trim();
    if (!_isValidUrl(normalized)) return null;
    return _ram[normalized];
  }

  static Future<Uint8List?> fetch(String url) {
    final normalized = url.trim();
    if (!_isValidUrl(normalized)) return Future<Uint8List?>.value(null);
    final hit = _ram[normalized];
    if (hit != null) return Future<Uint8List?>.value(hit);
    final active = _inflight[normalized];
    if (active != null) return active;

    final future = _load(normalized);
    _inflight[normalized] = future;
    future.whenComplete(() {
      if (identical(_inflight[normalized], future)) {
        _inflight.remove(normalized);
      }
    });
    return future;
  }

  static Future<Uint8List?> _downloadBytes(String url) async {
    await _acquireSlot();
    try {
      final uri = Uri.parse(url);
      final request = await _client.getUrl(uri).timeout(_timeout);
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((_) {});
        return null;
      }
      if (response.contentLength > _maxBytes) {
        await response.drain<void>().catchError((_) {});
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_timeout)) {
        if (builder.length + chunk.length > _maxBytes) {
          return null;
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    } finally {
      _releaseSlot();
    }
  }

  static Future<Uint8List?> _load(String url) async {
    final dir = _dir;
    final hash = _hashUrl(url);
    if (dir != null) {
      try {
        final file = File('${dir.path}/$hash.img');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty && bytes.length <= _maxBytes) {
            _diskKnown.add(url);
            _storeRam(url, bytes);
            return bytes;
          }
        }
      } catch (_) {
        // Ignore unreadable disk entry and fall back to network fetch.
      }
    }

    final bytes = await _downloadBytes(url);
    if (bytes == null) return null;
    if (dir != null) {
      try {
        await dir.create(recursive: true);
        final target = File('${dir.path}/$hash.img');
        final temp = File(
          '${dir.path}/$hash.${DateTime.now().microsecondsSinceEpoch}.tmp',
        );
        await temp.writeAsBytes(bytes, flush: true);
        await temp.rename(target.path);
        _diskKnown.add(url);
      } catch (_) {
        // Disk write is best-effort; RAM cache remains valid.
      }
    }

    _storeRam(url, bytes);
    return bytes;
  }
}

class CachedPoster extends StatefulWidget {
  const CachedPoster({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    this.radius = 10,
  });

  final String? url;
  final double width;
  final double height;
  final double radius;

  @override
  State<CachedPoster> createState() => _CachedPosterState();
}

class _CachedPosterState extends State<CachedPoster> {
  Uint8List? _bytes;
  File? _localFile;
  bool _syncHit = false;
  bool _visible = false;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    LocalImageStore.changes.addListener(_onLocalImagesChanged);
    _resolve();
  }

  @override
  void dispose() {
    LocalImageStore.changes.removeListener(_onLocalImagesChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CachedPoster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _resolve();
    }
  }

  void _onLocalImagesChanged() {
    if (!mounted) return;
    final url = widget.url?.trim() ?? '';
    if (!LocalImageStore.isLocalUri(url)) return;
    final token = _token;
    unawaited(
      LocalImageStore.resolveExistingAsync(url).then((file) {
        if (!mounted || token != _token || file == null) return;
        _applyLocalFile(file);
      }),
    );
  }

  void _applyLocalFile(File file) {
    if (_localFile?.path != file.path) {
      setState(() {
        _localFile = file;
        _bytes = null;
        _syncHit = true;
        _visible = true;
      });
    }
  }

  void _resolve() {
    final token = ++_token;
    final url = widget.url?.trim() ?? '';
    if (url.isEmpty) {
      _bytes = null;
      _localFile = null;
      _syncHit = false;
      _visible = false;
      return;
    }

    if (LocalImageStore.isLocalUri(url)) {
      _bytes = null;
      _localFile = LocalImageStore.resolveCached(url);
      _syncHit = _localFile != null;
      _visible = _syncHit;
      if (_localFile == null) {
        unawaited(
          LocalImageStore.resolveExistingAsync(url).then((file) {
            if (!mounted || token != _token || file == null) return;
            setState(() {
              _localFile = file;
              _bytes = null;
              _syncHit = true;
              _visible = true;
            });
          }),
        );
      }
      return;
    }
    _localFile = null;

    final diskFile = PosterCache.cachedFileSync(url);
    if (diskFile != null) {
      _bytes = null;
      _localFile = diskFile;
      _syncHit = true;
      _visible = true;
      return;
    }

    final cached = PosterCache.peek(url);
    if (cached != null) {
      _bytes = cached;
      _syncHit = true;
      _visible = true;
      return;
    }

    _bytes = null;
    _syncHit = false;
    _visible = false;

    unawaited(() async {
      final file = await PosterCache.fetchFile(url);
      if (!mounted || token != _token) return;
      if (file != null) {
        setState(() {
          _localFile = file;
          _bytes = null;
          _visible = true;
        });
        return;
      }
      final data = await PosterCache.fetch(url);
      if (!mounted || token != _token || data == null) return;
      setState(() {
        _bytes = data;
        _visible = true;
      });
    }());
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final iconSize = math.max(
      16.0,
      math.min(widget.width, widget.height) * 0.36,
    );
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final decodeWidth = math.max(1, (widget.width * dpr).round());

    Widget placeholder() => ColoredBox(
      color: lt.raised,
      child: Center(
        child: Icon(Icons.movie_outlined, color: lt.quiet, size: iconSize),
      ),
    );

    Widget buildBytes(Uint8List data) => Image.memory(
      data,
      width: widget.width,
      height: widget.height,
      fit: BoxFit.cover,
      cacheWidth: decodeWidth,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: false,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );

    Widget buildFile(File file) => Image.file(
      file,
      width: widget.width,
      height: widget.height,
      fit: BoxFit.cover,
      cacheWidth: decodeWidth,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: false,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            placeholder(),
            if (_localFile != null)
              buildFile(_localFile!)
            else if (_syncHit && _bytes != null)
              buildBytes(_bytes!)
            else
              AnimatedOpacity(
                opacity: _visible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: _bytes == null
                    ? const SizedBox.shrink()
                    : buildBytes(_bytes!),
              ),
          ],
        ),
      ),
    );
  }
}

/// Full-width cropped top banner for task cards and TaskEditor previews.
/// Supports both `local://banners/...` files and remote `http(s)://` URLs.
class TaskBannerImage extends StatefulWidget {
  const TaskBannerImage({
    required this.url,
    this.height = 112,
    this.topRadius = 18,
    this.bottomRadius = 0,
    this.fadeIntoSurface = true,
    super.key,
  });

  final String url;
  final double height;
  final double topRadius;
  final double bottomRadius;
  final bool fadeIntoSurface;

  @override
  State<TaskBannerImage> createState() => _TaskBannerImageState();
}

class _TaskBannerImageState extends State<TaskBannerImage> {
  Uint8List? _bytes;
  File? _localFile;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    LocalImageStore.changes.addListener(_onLocalImagesChanged);
    _resolve();
  }

  @override
  void dispose() {
    LocalImageStore.changes.removeListener(_onLocalImagesChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TaskBannerImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _resolve();
    }
  }

  void _onLocalImagesChanged() {
    if (!mounted) return;
    final url = widget.url.trim();
    if (!LocalImageStore.isLocalUri(url)) return;
    final token = _token;
    unawaited(
      LocalImageStore.resolveExistingAsync(url).then((file) {
        if (!mounted || token != _token || file == null) return;
        if (_localFile?.path != file.path) {
          setState(() {
            _localFile = file;
            _bytes = null;
          });
        }
      }),
    );
  }

  void _resolve() {
    final token = ++_token;
    final url = widget.url.trim();
    if (LocalImageStore.isLocalUri(url)) {
      _bytes = null;
      _localFile = LocalImageStore.resolveCached(url);
      if (_localFile == null) {
        unawaited(
          LocalImageStore.resolveExistingAsync(url).then((file) {
            if (!mounted || token != _token || file == null) return;
            setState(() => _localFile = file);
          }),
        );
      }
      return;
    }
    _localFile = null;
    final diskFile = PosterCache.cachedFileSync(url);
    if (diskFile != null) {
      _localFile = diskFile;
      _bytes = null;
      return;
    }
    final hit = PosterCache.peek(url);
    if (hit != null) {
      _bytes = hit;
      return;
    }
    _bytes = null;
    unawaited(() async {
      final file = await PosterCache.fetchFile(url);
      if (!mounted || token != _token) return;
      if (file != null) {
        setState(() {
          _localFile = file;
          _bytes = null;
        });
        return;
      }
      final data = await PosterCache.fetch(url);
      if (!mounted || token != _token || data == null) return;
      setState(() => _bytes = data);
    }());
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final radius = BorderRadius.vertical(
      top: Radius.circular(widget.topRadius),
      bottom: Radius.circular(widget.bottomRadius),
    );

    Widget? image;
    if (_localFile != null) {
      image = Image.file(
        _localFile!,
        fit: BoxFit.cover,
        cacheWidth: 640,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else if (_bytes != null) {
      image = Image.memory(
        _bytes!,
        fit: BoxFit.cover,
        cacheWidth: 640,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: lt.raised),
              child: Center(
                child: Icon(
                  Icons.panorama_outlined,
                  color: lt.quiet,
                  size: 24,
                ),
              ),
            ),
            ?image,
            if (widget.fadeIntoSurface)
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        lt.surface.withValues(alpha: 0),
                        lt.surface.withValues(alpha: 0.72),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
