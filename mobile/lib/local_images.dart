import 'dart:io';

import 'package:flutter/services.dart';

import 'library.dart';

/// Stores locally picked or clipboard-pasted covers and task banners inside the
/// active LettList data directory under `local://covers/<file>` and
/// `local://banners/<file>`.
class LocalImageStore {
  LocalImageStore._();

  static const int _maxBytes = 10 * 1024 * 1024;
  static final RegExp _uriPattern = RegExp(
    r'^local://(covers|banners)/([a-f0-9]{16}\.(?:png|jpg|webp|bmp))$',
  );

  static Directory? _rootDir;

  static void configure(Directory storageDir) {
    _rootDir = storageDir;
  }

  static bool isLocalUri(String? value) =>
      value != null && _uriPattern.hasMatch(value.trim());

  static File? resolve(String? uri) {
    final root = _rootDir;
    final trimmed = uri?.trim() ?? '';
    if (root == null) return null;
    final match = _uriPattern.firstMatch(trimmed);
    if (match == null) return null;
    return File('${root.path}/${match[1]}/${match[2]}');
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

  static Future<String?> saveBytes(
    Uint8List bytes, {
    required String bucket,
  }) async {
    if (bucket != 'covers' && bucket != 'banners') {
      throw ArgumentError.value(bucket, 'bucket');
    }
    final ext = detectExtension(bytes);
    if (ext == null) return null;
    final root = _rootDir;
    if (root == null) return null;
    final fileName = '${_hashBytes(bytes)}.$ext';
    final dir = Directory('${root.path}/$bucket');
    await dir.create(recursive: true);
    final target = File('${dir.path}/$fileName');
    if (!await target.exists()) {
      final temp = File(
        '${dir.path}/$fileName.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(target.path);
    }
    return 'local://$bucket/$fileName';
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
