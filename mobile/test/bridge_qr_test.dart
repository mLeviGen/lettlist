import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/bridge_qr.dart';

void main() {
  const ticket = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ';

  String offer(String server) => Uri(
    scheme: 'lettlist',
    host: 'pair',
    queryParameters: {'server': server, 'token': ticket},
  ).toString();

  test('QR accepts an HTTPS bridge and a private LAN bridge', () {
    expect(
      BridgeQrOffer.parse(offer('https://bridge.example.test'))?.server.host,
      'bridge.example.test',
    );
    expect(BridgeQrOffer.parse(offer('http://192.168.1.40:4535')), isNotNull);
  });

  test('QR rejects insecure public URLs, loopback and credentials', () {
    for (final server in [
      'http://bridge.example.test',
      'https://127.0.0.1:4535',
      'https://[::1]:4535',
      'https://name:password@bridge.example.test',
      'https://bridge.example.test?key=example',
    ]) {
      expect(BridgeQrOffer.parse(offer(server)), isNull, reason: server);
    }
  });

  test('QR accepts only the expected scheme and unambiguous fields', () {
    final link = offer('https://bridge.example.test');
    expect(BridgeQrOffer.parse('$link&token=$ticket'), isNull);
    expect(BridgeQrOffer.parse('$link&key=secret'), isNull);
    expect(BridgeQrOffer.parse(link.replaceFirst(ticket, '000000')), isNull);
    expect(
      BridgeQrOffer.parse(link.replaceFirst('lettlist:', 'lettudio:')),
      isNull,
    );
  });
}
