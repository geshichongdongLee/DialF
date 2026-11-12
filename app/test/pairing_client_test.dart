// PinnedPairingClient：用 openssl 生成真实自签证书起本地 TLS 桩，验证
// SHA-256 pin 接受/拒绝、token 流程与错误分类。桩只绑 127.0.0.1 临时端口，
// 证书文件随测试结束销毁；假密钥与假 token，不含任何真实敏感数据。

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dialf_phone/pairing_client.dart';
import 'package:dialf_phone/pairing_qr.dart';

final _token = 'c' * 64;
final _key = 'test-shared-key-fake';

class _TlsStub {
  late HttpServer server;
  late int port;
  late String fingerprint;
  final String tmp;
  String? boundClient;
  SecurityContext? contextOverride;

  _TlsStub(this.tmp);

  static Future<_TlsStub> start() async {
    final tmp =
        await Directory.systemTemp.createTemp('pairing-stub-');
    final keyPath = '${tmp.path}/k.pem';
    final certPath = '${tmp.path}/c.pem';
    var r = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048', '-keyout', keyPath,
      '-out', certPath, '-days', '1', '-nodes',
      '-subj', '/CN=pairing-stub'
    ]);
    if (r.exitCode != 0) throw StateError('openssl 不可用：${r.stderr}');
    r = await Process.run(
        'openssl', ['x509', '-in', certPath, '-outform', 'DER'],
        stdoutEncoding: null);
    final fp = sha256.convert(r.stdout as List<int>).toString();

    final stub = _TlsStub(tmp.path)..fingerprint = fp;
    final ctx = SecurityContext()
      ..useCertificateChain(certPath)
      ..usePrivateKey(keyPath);
    stub.server = await HttpServer.bindSecure(
        '127.0.0.1', 0, ctx);
    stub.port = stub.server.port;
    stub.server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      Map<String, dynamic> out;
      var code = 200;
      final data = jsonDecode(body) as Map<String, dynamic>;
      if (data['token'] != _token) {
        code = 403;
        out = {'error': 'forbidden'};
      } else if (data['client'] == null) {
        code = 403;
        out = {'error': 'client_required'};
      } else if (stub.boundClient != null && stub.boundClient != data['client']) {
        code = 403;
        out = {'error': 'client_conflict'};
      } else if (req.uri.path == '/pair') {
        stub.boundClient ??= data['client'] as String;
        code = 202;
        out = {'status': 'pending'};
      } else if (req.uri.path == '/pair/claim') {
        out = {
          'status': 'ok',
          'computer_name': 'stub-mac',
          'dialf_addr': '192.168.1.5:8765',
          'shared_key': _key,
        };
      } else if (req.uri.path == '/pair/receipt') {
        out = {'status': 'ok'};
      } else {
        code = 404;
        out = {'error': 'not_found'};
      }
      req.response
        ..statusCode = code
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(out))
        ..close();
    });
    return stub;
  }

  Future<void> close() async {
    await server.close(force: true);
    await Directory(tmp).delete(recursive: true);
  }
}

PairingQr _qr(String fp, int port, {String addr = '127.0.0.1'}) => PairingQr(
      address: addr,
      port: port,
      certFingerprint: fp,
      token: _token,
      expiresAtEpoch:
          DateTime.now().millisecondsSinceEpoch ~/ 1000 + 120,
      computerName: 'stub-mac',
    );

void main() {
  late _TlsStub stub;

  setUpAll(() async {
    stub = await _TlsStub.start();
  });
  tearDownAll(() async {
    await stub.close();
  });

  test('pin 匹配：提交/取回/回执全通', () async {
    final client = PinnedPairingClient(_qr(stub.fingerprint, stub.port));
    await client.submit(deviceName: 'K50 测试机');
    final config = await client.claim();
    expect(config, isNotNull);
    expect(config!.sharedKey, _key);
    expect(config.dialfAddr, '192.168.1.5:8765');
    await client.receipt();
    expect(client.pinChecks, greaterThan(0),
        reason: '任何证书都必须经过精确 pin 校验');
    expect(client.clientNonce.length, greaterThanOrEqualTo(8));
    client.close();
  });

  test('pin 不符：任何请求前即拒绝（可能被拦截）', () async {
    final client = PinnedPairingClient(_qr('d' * 64, stub.port));
    // expectLater＋await：等待异步握手完成后再断言回调确被调用
    // （裸 expect(fn, throwsA) 只注册不等待，pinChecks 会与握手竞速）
    await expectLater(client.submit(deviceName: 'x'),
        throwsA(predicate((e) => e.toString().contains('指纹不匹配'))));
    expect(client.pinChecks, greaterThan(0));
    client.close();
  });

  test('客户端凭据独立且每次实例化不同（R7）', () {
    final a = PinnedPairingClient(_qr(stub.fingerprint, stub.port));
    final b = PinnedPairingClient(_qr(stub.fingerprint, stub.port));
    expect(a.clientNonce, isNot(b.clientNonce));
    a.close();
    b.close();
  });

  test('错误 token：分类为凭据无效', () async {
    final badQr = PairingQr(
      address: '127.0.0.1',
      port: stub.port,
      certFingerprint: stub.fingerprint,
      token: 'e' * 64,
      expiresAtEpoch:
          DateTime.now().millisecondsSinceEpoch ~/ 1000 + 120,
      computerName: 'stub-mac',
    );
    final client = PinnedPairingClient(badQr);
    expect(() => client.submit(deviceName: 'x'),
        throwsA(predicate((e) => e.toString().contains('无效'))));
    client.close();
  });
}
