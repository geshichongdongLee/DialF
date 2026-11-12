import 'package:flutter_test/flutter_test.dart';

import 'package:dialf_phone/pairing_qr.dart';

Map<String, Object> _valid() => {
      'v': 1,
      'addr': '192.168.1.5',
      'port': 54321,
      'fp': 'a' * 64,
      'token': 'b' * 64,
      'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 120,
      'name': '办公 MacBook',
    };

String _json(Map<String, Object> m) =>
    m.entries.map((e) => '"${e.key}":${e.value is String ? '"${e.value}"' : e.value}').join(',');

void main() {
  group('PairingQr.parse', () {
    test('合法负载解析成功且未过期', () {
      final qr = PairingQr.parse('{${_json(_valid())}}');
      expect(qr.address, '192.168.1.5');
      expect(qr.port, 54321);
      expect(qr.certFingerprint, 'a' * 64);
      expect(qr.token, 'b' * 64);
      expect(qr.computerName, '办公 MacBook');
      expect(qr.isExpired, isFalse);
    });

    test('非 JSON / 非对象一律拒绝', () {
      for (final raw in ['', 'not-a-qr', '[]', '123', '"str"', '{"v":1}']) {
        expect(() => PairingQr.parse(raw),
            throwsA(isA<PairingQrFormatException>()), reason: raw);
      }
    });

    test('版本不受支持拒绝', () {
      final m = _valid()..['v'] = 2;
      expect(() => PairingQr.parse('{${_json(m)}}'),
          throwsA(predicate((e) => e.toString().contains('版本'))));
    });

    test('过期拒绝（含时间提示）', () {
      final m = _valid()..['exp'] = 1000;
      expect(() => PairingQr.parse('{${_json(m)}}'),
          throwsA(predicate((e) => e.toString().contains('过期'))));
    });

    test('地址形态：只收局域网私网 IPv4', () {
      for (final bad in ['127.0.0.1', '169.254.1.1', '0.0.0.0', '8.8.8.8',
          'example.com', '::1', '192.168.1.256', '192.168.01.5', '10.0.0.300']) {
        final m = _valid()..['addr'] = bad;
        expect(() => PairingQr.parse('{${_json(m)}}'),
            throwsA(predicate((e) => e.toString().contains('地址'))), reason: bad);
      }
      for (final good in ['10.0.0.8', '172.16.1.1', '192.168.1.5']) {
        final m = _valid()..['addr'] = good;
        expect(PairingQr.parse('{${_json(m)}}').address, good, reason: good);
      }
    });

    test('端口必须 >1024 且 ≤65535', () {
      for (final bad in [0, 80, 1024, 65536, -1]) {
        final m = _valid()..['port'] = bad;
        expect(() => PairingQr.parse('{${_json(m)}}'),
            throwsA(isA<PairingQrFormatException>()), reason: '$bad');
      }
    });

    test('指纹必须 64 位 hex、token 限长 hex', () {
      for (final fp in ['zz' * 32, 'abc', 'a' * 63, 'a' * 65]) {
        final m = _valid()..['fp'] = fp;
        expect(() => PairingQr.parse('{${_json(m)}}'),
            throwsA(isA<PairingQrFormatException>()), reason: fp);
      }
      for (final tok in ['', 'short', 'x' * 200, 'zz' * 32]) {
        final m = _valid()..['token'] = tok;
        expect(() => PairingQr.parse('{${_json(m)}}'),
            throwsA(isA<PairingQrFormatException>()), reason: tok);
      }
    });

    test('缺字段一律拒绝', () {
      for (final key in ['addr', 'port', 'fp', 'token', 'exp']) {
        final m = _valid()..remove(key);
        expect(() => PairingQr.parse('{${_json(m)}}'),
            throwsA(isA<PairingQrFormatException>()), reason: key);
      }
    });
  });
}
