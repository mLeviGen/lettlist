import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import 'library.dart';

/// Stores locally picked or clipboard-pasted covers and task banners inside the
/// active LettList data directory under `local://covers/<file>` and
/// `local://banners/<file>`.
class LocalImageStore {
  LocalImageStore._();

  static const int _maxBytes = 10 * 1024 * 1024;
  static const int maxBannerSyncBytes = 600 * 1024;
  static const int maxCoverSyncBytes = 220 * 1024;
  static const int hardMaxSyncBytes = 2 * 1024 * 1024;

  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static final RegExp _uriPattern = RegExp(
    r'^local://(covers|banners)/([a-f0-9]{16}\.(?:png|jpg|webp|bmp))$',
  );
  static final RegExp _docNamePattern = RegExp(
    r'^img\.(covers|banners)\.([a-f0-9]{16}\.(?:png|jpg|webp|bmp))$',
  );

  static Directory? _rootDir;

  /// Known existence of local image files by path, so widgets never hit the
  /// disk synchronously while a list is scrolling.
  static final Map<String, bool> _existsCache = <String, bool>{};

  static void configure(Directory storageDir) {
    if (_rootDir?.path != storageDir.path) _existsCache.clear();
    _rootDir = storageDir;
  }

  /// Returns the file only when it is already known to exist (no disk access).
  static File? resolveCached(String? uri, {Directory? root}) {
    final file = resolve(uri, root: root);
    if (file == null) return null;
    return _existsCache[file.path] == true ? file : null;
  }

  /// Checks existence asynchronously and remembers the result.
  static Future<File?> resolveExistingAsync(
    String? uri, {
    Directory? root,
  }) async {
    final file = resolve(uri, root: root);
    if (file == null) return null;
    final known = _existsCache[file.path];
    if (known != null) return known ? file : null;
    bool exists;
    try {
      exists = await file.exists();
    } catch (_) {
      exists = false;
    }
    _existsCache[file.path] = exists;
    return exists ? file : null;
  }

  static bool isLocalUri(String? value) =>
      value != null && _uriPattern.hasMatch(value.trim());

  static File? resolve(String? uri, {Directory? root}) {
    final resolvedRoot = root ?? _rootDir;
    final trimmed = uri?.trim() ?? '';
    if (resolvedRoot == null) return null;
    final match = _uriPattern.firstMatch(trimmed);
    if (match == null) return null;
    return File('${resolvedRoot.path}/${match[1]}/${match[2]}');
  }

  static File? resolveExisting(String? uri, {Directory? root}) {
    final file = resolve(uri, root: root);
    if (file != null && file.existsSync()) return file;
    return null;
  }

  static String? docNameForUri(String uri) {
    final match = _uriPattern.firstMatch(uri.trim());
    if (match == null) return null;
    return 'img.${match[1]}.${match[2]}';
  }

  static String? uriFromDocName(String docName) {
    final match = _docNamePattern.firstMatch(docName.trim());
    if (match == null) return null;
    return 'local://${match[1]}/${match[2]}';
  }

  static String? mimeForExtension(String? ext) {
    switch (ext?.trim().toLowerCase()) {
      case 'png':
        return 'image/png';
      case 'jpg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      case 'bmp':
        return 'image/bmp';
      default:
        return null;
    }
  }

  static String? detectExtension(Uint8List bytes) {
    if (bytes.length < 4 || bytes.length > _maxBytes) return null;
    // PNG: 89 50 4E 47
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'jpg';
    }
    // WebP: RIFF....WEBP
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    // BMP: 42 4D
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'bmp';
    }
    return null;
  }

  static String _hashBytes(Uint8List bytes) {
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

  static void _evictFromImageCache(File target) {
    try {
      PaintingBinding.instance.imageCache.evict(FileImage(target));
    } catch (_) {
      // Ignore in non-widget tests where PaintingBinding is not initialized.
    }
  }

  static Future<void> _writeAtomic(File target, Uint8List bytes) async {
    await target.parent.create(recursive: true);
    final temp = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(target.path);
    _existsCache[target.path] = true;
  }

  static Future<Uint8List?> optimizeBytes(
    Uint8List bytes, {
    required String bucket,
    int? maxBytes,
  }) async {
    final limit =
        maxBytes ?? (bucket == 'banners' ? maxBannerSyncBytes : maxCoverSyncBytes);
    final ext = detectExtension(bytes);
    if (ext == null) return null;
    if (ext != 'bmp' && bytes.length <= limit) return bytes;

    // Ширину берём из заголовка файла, не декодируя картинку целиком.
    int origWidth;
    ui.ImmutableBuffer? probeBuffer;
    ui.ImageDescriptor? probe;
    try {
      probeBuffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      probe = await ui.ImageDescriptor.encoded(probeBuffer);
      origWidth = probe.width;
    } catch (_) {
      return bytes.length <= hardMaxSyncBytes ? bytes : null;
    } finally {
      probe?.dispose();
      probeBuffer?.dispose();
    }

    if (origWidth <= 0) {
      return bytes.length <= hardMaxSyncBytes ? bytes : null;
    }

    final rawTargets =
        bucket == 'banners' ? const [960, 720, 560, 420] : const [360, 280, 220];
    final targets = <int>[];
    for (final w in rawTargets) {
      final clamped = math.min(w, origWidth);
      if (clamped > 0 && !targets.contains(clamped)) {
        targets.add(clamped);
      }
    }

    Uint8List? smallest;
    for (final w in targets) {
      ui.Codec? codec;
      ui.FrameInfo? frame;
      try {
        codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: w == origWidth ? null : w,
        );
        frame = await codec.getNextFrame();
        final byteData = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (byteData == null) continue;
        final png = byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        );
        if (png.length <= limit) return png;
        if (smallest == null || png.length < smallest.length) {
          smallest = png;
        }
      } catch (_) {
        // Continue trying smaller widths if decode/encode fails.
      } finally {
        frame?.image.dispose();
        codec?.dispose();
      }
    }

    if (smallest != null && smallest.length <= hardMaxSyncBytes) {
      if (ext != 'bmp' &&
          bytes.length <= hardMaxSyncBytes &&
          smallest.length >= bytes.length) {
        return bytes;
      }
      return smallest;
    }
    return bytes.length <= hardMaxSyncBytes ? bytes : null;
  }

  static Future<String?> saveBytes(
    Uint8List bytes, {
    required String bucket,
  }) async {
    if (bucket != 'covers' && bucket != 'banners') {
      throw ArgumentError.value(bucket, 'bucket');
    }
    final initialExt = detectExtension(bytes);
    if (initialExt == null) return null;
    var payload = bytes;
    var ext = initialExt;
    if (initialExt == 'bmp') {
      final optimized = await optimizeBytes(bytes, bucket: bucket);
      if (optimized != null) {
        final optimizedExt = detectExtension(optimized);
        if (optimizedExt != null) {
          payload = optimized;
          ext = optimizedExt;
        }
      }
    }
    final root = _rootDir;
    if (root == null) return null;
    final fileName = '${_hashBytes(payload)}.$ext';
    final target = File('${root.path}/$bucket/$fileName');
    if (!await target.exists()) {
      await _writeAtomic(target, payload);
      _evictFromImageCache(target);
      changes.value++;
    }
    return 'local://$bucket/$fileName';
  }

  static Future<bool> writeSyncedBytes(
    String uri,
    Uint8List bytes, {
    Directory? root,
  }) async {
    if (!isLocalUri(uri) ||
        detectExtension(bytes) == null ||
        bytes.length > _maxBytes) {
      return false;
    }
    final target = resolve(uri, root: root);
    if (target == null) return false;
    await _writeAtomic(target, bytes);
    _evictFromImageCache(target);
    changes.value++;
    return true;
  }

  static Future<Uint8List?> pickImageBytes() async {
    try {
      return await device.invokeMethod<Uint8List>('pickImage');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<Uint8List?> readClipboardImageBytes() async {
    try {
      return await device.invokeMethod<Uint8List>('readClipboardImage');
    } on MissingPluginException {
      return null;
    }
  }
}
