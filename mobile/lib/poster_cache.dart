import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'themes.dart';

class PosterCache {
  PosterCache._();

  static const int _maxRamEntries = 256;
  static const int _maxBytes = 8 * 1024 * 1024;
  static const Duration _timeout = Duration(seconds: 10);

  static Directory? _dir;
  static final Map<String, Uint8List> _ram = <String, Uint8List>{};
  static final Map<String, Future<Uint8List?>> _inflight =
      <String, Future<Uint8List?>>{};
  static final HttpClient _client = HttpClient()..connectionTimeout = _timeout;

  static void configure(Directory cacheDir) {
    _dir = cacheDir;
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

  static Future<Uint8List?> _load(String url) async {
    final dir = _dir;
    final hash = _hashUrl(url);
    if (dir != null) {
      try {
        final file = File('${dir.path}/$hash.img');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty && bytes.length <= _maxBytes) {
            _storeRam(url, bytes);
            return bytes;
          }
        }
      } catch (_) {
        // Ignore unreadable disk entry and fall back to network fetch.
      }
    }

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
      if (bytes.isEmpty) return null;

      if (dir != null) {
        try {
          await dir.create(recursive: true);
          final target = File('${dir.path}/$hash.img');
          final temp = File(
            '${dir.path}/$hash.${DateTime.now().microsecondsSinceEpoch}.tmp',
          );
          await temp.writeAsBytes(bytes, flush: true);
          await temp.rename(target.path);
        } catch (_) {
          // Disk write is best-effort; RAM cache remains valid.
        }
      }

      _storeRam(url, bytes);
      return bytes;
    } catch (_) {
      return null;
    }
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
  bool _syncHit = false;
  bool _visible = false;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant CachedPoster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _resolve();
    }
  }

  void _resolve() {
    final token = ++_token;
    final url = widget.url?.trim() ?? '';
    if (url.isEmpty) {
      _bytes = null;
      _syncHit = false;
      _visible = false;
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

    unawaited(
      PosterCache.fetch(url).then((data) {
        if (!mounted || token != _token || data == null) return;
        setState(() {
          _bytes = data;
          _visible = true;
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final iconSize = math.max(
      16.0,
      math.min(widget.width, widget.height) * 0.36,
    );
    final decodeWidth = math.max(1, (widget.width * 2.5).round());

    Widget placeholder() => ColoredBox(
      color: lt.raised,
      child: Center(
        child: Icon(Icons.movie_outlined, color: lt.quiet, size: iconSize),
      ),
    );

    Widget buildImage(Uint8List data) => Image.memory(
      data,
      width: widget.width,
      height: widget.height,
      fit: BoxFit.cover,
      cacheWidth: decodeWidth,
      gaplessPlayback: true,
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
            if (_syncHit && _bytes != null)
              buildImage(_bytes!)
            else
              AnimatedOpacity(
                opacity: _visible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: _bytes == null
                    ? const SizedBox.shrink()
                    : buildImage(_bytes!),
              ),
          ],
        ),
      ),
    );
  }
}
