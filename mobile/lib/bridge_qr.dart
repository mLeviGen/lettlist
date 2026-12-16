import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'l10n.dart';
import 'ui_parts.dart';

final class BridgeQrOffer {
  const BridgeQrOffer._(this.server, this._ticket);

  final Uri server;
  final String _ticket;

  static BridgeQrOffer? parse(String raw) {
    if (raw.length > 2000) return null;
    final link = Uri.tryParse(raw.trim());
    if (link == null ||
        link.scheme != 'lettlist' ||
        link.host != 'pair' ||
        link.userInfo.isNotEmpty ||
        link.hasPort ||
        (link.path.isNotEmpty && link.path != '/') ||
        link.hasFragment) {
      return null;
    }

    try {
      final fields = link.queryParametersAll;
      if (fields.length != 2 ||
          fields['server']?.length != 1 ||
          fields['token']?.length != 1) {
        return null;
      }
      final server = Uri.tryParse(fields['server']!.single);
      final ticket = fields['token']!.single;
      if (server == null ||
          !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(ticket) ||
          server.host.isEmpty ||
          server.userInfo.isNotEmpty ||
          server.hasQuery ||
          server.hasFragment ||
          server.host.toLowerCase() == 'localhost' ||
          (InternetAddress.tryParse(server.host)?.isLoopback ?? false) ||
          (server.scheme != 'https' &&
              (server.scheme != 'http' || !_isPrivateLan(server.host)))) {
        return null;
      }
      return BridgeQrOffer._(server, ticket);
    } on FormatException {
      return null;
    }
  }

  static bool _isPrivateLan(String host) {
    if (host.toLowerCase().endsWith('.local')) return true;
    final address = InternetAddress.tryParse(host);
    if (address?.type != InternetAddressType.IPv4) return false;
    final bytes = address!.rawAddress;
    return bytes[0] == 10 ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31);
  }

  Future<String> redeem() async {
    const timeout = Duration(seconds: 8);
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final base = server.path.replaceFirst(RegExp(r'/+$'), '');
      final request = await client
          .postUrl(server.replace(path: '$base/v1/pair/qr/redeem'))
          .timeout(timeout);
      request.followRedirects = false;
      final payload = utf8.encode(jsonEncode({'token': _ticket}));
      request.headers.contentType = ContentType.json;
      request.contentLength = payload.length;
      request.add(payload);
      final response = await request.close().timeout(timeout);
      if (response.statusCode == 404) {
        throw FormatException(
          tr('QR-код недействителен или уже использован.'),
        );
      }
      if (response.statusCode != 200) {
        throw FormatException(tr('Мост отклонил QR-код.'));
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(timeout)) {
        if (bytes.length + chunk.length > 4096) {
          throw FormatException(tr('Мост вернул слишком длинный ответ.'));
        }
        bytes.addAll(chunk);
      }
      final Object? data;
      try {
        data = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw FormatException(tr('Мост вернул некорректный ответ.'));
      }
      final key = data is Map ? data['key'] : null;
      if (key is! String || !RegExp(r'^[!-~]{24,512}$').hasMatch(key)) {
        throw FormatException(tr('Мост не вернул ключ подключения.'));
      }
      return key;
    } on IOException {
      throw FormatException(tr('Не удалось связаться с мостом.'));
    } on TimeoutException {
      throw FormatException(
        tr('Мост не ответил вовремя. Создай новый QR-код.'),
      );
    } finally {
      client.close(force: true);
    }
  }
}

class PairQrScanner<T> extends StatefulWidget {
  const PairQrScanner({required this.parse, super.key});

  final T? Function(String) parse;

  @override
  State<PairQrScanner<T>> createState() => _PairQrScannerState<T>();
}

class _PairQrScannerState<T> extends State<PairQrScanner<T>> {
  final bool _cameraSupported = Platform.isAndroid || Platform.isIOS;
  MobileScannerController? _scanner;
  bool _returned = false;
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    if (_cameraSupported) {
      _scanner = MobileScannerController(
        formats: const [BarcodeFormat.qrCode],
      );
    }
  }

  @override
  void dispose() {
    if (_scanner != null) {
      unawaited(_scanner!.dispose());
    }
    super.dispose();
  }

  void _detect(BarcodeCapture capture) {
    if (_returned || !mounted) return;
    for (final barcode in capture.barcodes) {
      final offer = widget.parse(barcode.rawValue ?? '');
      if (offer == null) continue;
      _returned = true;
      Navigator.of(context).pop(offer);
      return;
    }
    if (!_invalid) setState(() => _invalid = true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ScrolledHeaderColumn(
      header: (scrolled) =>
          LettSubpageHeader(title: tr('Сканировать QR-код'), scrolled: scrolled),
      body: Builder(
        builder: (context) => Padding(
          padding: EdgeInsets.only(top: HeaderInset.of(context)),
          child: _cameraSupported && _scanner != null
              ? Column(
                  children: [
                    Expanded(
                      child: MobileScanner(
                        controller: _scanner!,
                        onDetect: _detect,
                        errorBuilder: (context, error) => Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              tr(
                                'Камера недоступна. Разреши доступ к ней в настройках Android.',
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ),
                    ),
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _invalid
                              ? tr('Покажи QR-код подключения LettList.')
                              : tr('Наведи камеру на QR-код в LettList на ПК.'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                )
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      tr(
                        'Сканирование камерой доступно на телефоне. Используйте 6-значный код подключения.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
        ),
      ),
    ),
  );
}
