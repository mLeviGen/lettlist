import 'dart:convert';
import 'dart:typed_data';

import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:test/test.dart';

void main() {
  group('ServerUrlValidator', () {
    test('normalizes valid https and local dev http URLs', () {
      expect(
        ServerUrlValidator.normalize('https://hub.lettcups.top/'),
        'https://hub.lettcups.top',
      );
      expect(
        ServerUrlValidator.normalize('http://127.0.0.1:8080/'),
        'http://127.0.0.1:8080',
      );
      expect(
        ServerUrlValidator.normalize('http://localhost:8080'),
        'http://localhost:8080',
      );
      expect(
        ServerUrlValidator.normalize('http://192.168.1.42:8080'),
        'http://192.168.1.42:8080',
      );
      expect(
        ServerUrlValidator.normalize('http://10.0.0.5:8080'),
        'http://10.0.0.5:8080',
      );
      expect(
        ServerUrlValidator.normalize('http://hub.local:8080'),
        'http://hub.local:8080',
      );
    });

    test('rejects insecure remote http, credentials, paths, and scripts', () {
      expect(ServerUrlValidator.normalize(''), isNull);
      expect(ServerUrlValidator.normalize('http://hub.lettcups.top'), isNull);
      expect(
        ServerUrlValidator.normalize('https://user:pass@hub.lettcups.top'),
        isNull,
      );
      expect(
        ServerUrlValidator.normalize('https://hub.lettcups.top/api'),
        isNull,
      );
      expect(
        ServerUrlValidator.normalize('https://hub.lettcups.top?x=1'),
        isNull,
      );
      expect(
        ServerUrlValidator.normalize('https://hub.lettcups.top#frag'),
        isNull,
      );
      expect(ServerUrlValidator.normalize('javascript:alert(1)'), isNull);
      expect(
        ServerUrlValidator.normalize('https://hub.lett\u0000.top'),
        isNull,
      );
    });
  });

  group('PairQrPayload', () {
    test('roundtrips v2 payload and parses legacy v1 payload', () {
      const payload = PairQrPayload(
        version: 2,
        vps: 'https://hub.lettcups.top',
        code: '123456',
        secret: 'AbCdEfGhIjKlMnOpQrStUv',
        user: 'alice',
        app: 'lettudio',
      );
      final parsed = PairQrPayload.parse(payload.toUri());
      expect(parsed, isNotNull);
      expect(parsed!.version, 2);
      expect(parsed.code, '123456');
      expect(parsed.secret, 'AbCdEfGhIjKlMnOpQrStUv');
      expect(parsed.vps, 'https://hub.lettcups.top');
      expect(parsed.user, 'alice');
      expect(parsed.app, 'lettudio');

      final v1Json = jsonEncode({
        'v': 1,
        'vps': 'https://hub.lettcups.top',
        'code': '654321',
        'lan': '',
        'lanCode': '',
        'user': 'bob',
      });
      final v1Raw =
          'lettudio://pair?d=${base64Url.encode(utf8.encode(v1Json)).replaceAll('=', '')}';
      final v1Parsed = PairQrPayload.parse(v1Raw);
      expect(v1Parsed, isNotNull);
      expect(v1Parsed!.version, 1);
      expect(v1Parsed.code, '654321');
      expect(v1Parsed.secret, isNull);
    });

    test('rejects malformed, remote-http, or oversized payloads', () {
      expect(PairQrPayload.parse('https://evil.example/?d=abc'), isNull);
      expect(PairQrPayload.parse('lettudio://pair?d=!!!'), isNull);

      String encodeMap(Map<String, dynamic> m) =>
          'lettudio://pair?d=${base64Url.encode(utf8.encode(jsonEncode(m)))}';

      expect(
        PairQrPayload.parse(encodeMap({'v': 2, 'code': '123456'})),
        isNull,
      );
      expect(
        PairQrPayload.parse(
          encodeMap({'v': 2, 'code': '12345', 'k': 'AbCdEfGhIjKlMnOpQrStUv'}),
        ),
        isNull,
      );
      expect(
        PairQrPayload.parse(
          encodeMap({
            'v': 2,
            'vps': 'http://evil.example',
            'code': '123456',
            'k': 'AbCdEfGhIjKlMnOpQrStUv',
          }),
        ),
        isNull,
      );
      expect(PairQrPayload.parse('lettudio://pair?d=${'a' * 5000}'), isNull);
    });
  });

  group('ApproveQrPayload', () {
    test('builds, parses URI and direct token', () {
      const tok = 'lh_la_0123456789abcdefghijklmnopqrstuvwxyz';
      expect(ApproveQrPayload.parse(ApproveQrPayload.buildUri(tok)), tok);
      expect(ApproveQrPayload.parse(tok), tok);
    });

    test('rejects foreign schemes and malformed tokens', () {
      expect(
        ApproveQrPayload.parse(
          'https://hub.lettcups.top?t=lh_la_1234567890abcdef',
        ),
        isNull,
      );
      expect(ApproveQrPayload.parse('letthub://approve?t=bad'), isNull);
      expect(
        ApproveQrPayload.parse('letthub://other?t=lh_la_0123456789abcdef'),
        isNull,
      );
      expect(
        ApproveQrPayload.parse(
          'letthub://approve?t=lh_la_0123456789abcdef&t=lh_la_aaaaaaaaaaaaaaaa',
        ),
        isNull,
      );
    });
  });

  group('AvatarValidator', () {
    test('accepts PNG and JPEG within 256 KiB and rejects SVG/oversize', () {
      final png = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x00,
      ]);
      final jpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00]);
      final svg = Uint8List.fromList(utf8.encode('<svg></svg>'));
      final huge = Uint8List(256 * 1024 + 1)..setRange(0, 8, png);

      expect(AvatarValidator.detectMime(png), 'image/png');
      expect(AvatarValidator.detectMime(jpg), 'image/jpeg');
      expect(AvatarValidator.detectMime(Uint8List(0)), isNull);
      expect(AvatarValidator.detectMime(svg), isNull);
      expect(AvatarValidator.detectMime(huge), isNull);
    });
  });
}
