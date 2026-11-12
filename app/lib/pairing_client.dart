import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'pairing_qr.dart';

/// 配对结果（claim 返回）：DialF 地址、共享密钥与电脑显示名。
/// 密钥只用于写入原生私有存储，不打印、不进日志。
class PairedConfig {
  final String dialfAddr;
  final String sharedKey;
  final String computerName;
  const PairedConfig({
    required this.dialfAddr,
    required this.sharedKey,
    required this.computerName,
  });
}

/// 配对传输步骤（PinnedPairingClient 的接口形状；PairingFlow 依赖此抽象，
/// 测试可注入假传输而无需真实 TLS）。
abstract class PairingTransport {
  Future<void> submit({required String deviceName});
  Future<PairedConfig?> claim();
  Future<void> receipt();
  void close();
}

/// 配对流程状态（驱动扫码页 UI；与电脑端会话状态机对齐）。
enum PairStage {
  submitting,   // 提交配对请求中
  pending,      // 等待电脑端用户批准
  claiming,     // 已批准，取回配置中
  saving,       // 写入原生私有存储中
  done,         // 手机已确认保存（回执已送达）
}

class PairRejected implements Exception {
  final String message;
  const PairRejected(this.message);
  @override
  String toString() => message;
}

/// 仅向二维码指定的、经 SHA-256 指纹精确校验的端点发起请求：
/// 空信任域保证 badCertificateCallback 对一切证书都被调用（系统受信证书
/// 也不能绕过 pin）；禁代理与重定向、请求/响应目标即二维码地址、响应限长。
class PinnedPairingClient implements PairingTransport {
  final PairingQr qr;
  final Duration timeout;
  HttpClient? _client;

  /// 本客户端凭据（R7：首个绑定，回执/重投必须同一客户端；防他端抢读/伪造）。
  final String clientNonce =
      Random.secure().nextInt(1 << 30).toRadixString(16).padLeft(8, '0') +
          Random.secure().nextInt(1 << 30).toRadixString(16).padLeft(8, '0');

  /// pin 校验被调用次数（安全边界可观测：任何证书都必须过 pin）。
  int pinChecks = 0;

  PinnedPairingClient(this.qr, {this.timeout = const Duration(seconds: 8)});

  static const _maxBodyBytes = 8 * 1024;

  HttpClient _newClient() {
    // 空信任域：所有证书（含系统可链出的）都走 badCertificateCallback，
    // 在发送任何敏感信息前完成精确 pin；系统受信证书不能跳过校验（R8）。
    final c = HttpClient(context: SecurityContext(withTrustedRoots: false));
    c.connectionTimeout = timeout;
    c.findProxy = (_) => 'DIRECT'; // 禁代理：只直连二维码指定端点
    c.badCertificateCallback = (X509Certificate cert, String host, int port) {
      pinChecks++;
      // 精确 SHA-256 pin＋目标主机即二维码地址
      final fp = sha256.convert(cert.der).toString();
      return fp == qr.certFingerprint.toLowerCase() && host == qr.address;
    };
    return c;
  }

  @override
  void close() {
    _client?.close(force: true);
    _client = null;
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final client = _client ??= _newClient();
    try {
      final uri = Uri(
          scheme: 'https', host: qr.address, port: qr.port, path: '/$path');
      final req = await client.postUrl(uri).timeout(timeout)
        ..followRedirects = false; // 禁重定向：防止把 token 引到其它目标
      req.headers.contentType = ContentType.json;
      // 显式 Content-Length：不设时 Dart 用 chunked 编码，服务端按长度限流
      // 读体会拒绝——跨语言实测（联合测试）抓到的真实互操作点
      final bodyBytes = utf8.encode(jsonEncode({...body, 'client': clientNonce}));
      req.headers.contentLength = bodyBytes.length;
      req.add(bodyBytes);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode == 429) {
        throw const PairRejected('请求过于频繁，请稍后再试');
      }
      // 响应限长：防异常大响应（8KB 上限，配对响应均远小于此）
      final chunks = <int>[];
      var total = 0;
      await for (final chunk in resp.timeout(timeout)) {
        total += chunk.length;
        if (total > _maxBodyBytes) {
          throw const PairRejected('配对服务返回异常');
        }
        chunks.addAll(chunk);
      }
      Map<String, dynamic> data;
      try {
        data = jsonDecode(utf8.decode(chunks)) as Map<String, dynamic>;
      } catch (_) {
        throw const PairRejected('配对服务返回异常');
      }
      if (resp.statusCode == 403) {
        throw const PairRejected('配对凭据无效或已被使用，请重新扫码');
      }
      if (resp.statusCode == 410) {
        throw const PairRejected('配对码已过期或被取消，请重新扫码');
      }
      if (resp.statusCode == 409) {
        throw const PairRejected('电脑端配置在配对中变化，已中止：请重新扫码');
      }
      if (data.containsKey('error')) {
        // 已知状态码之外的服务端拒绝（如请求体超限）一律显式失败，不静默吞掉
        throw const PairRejected('配对服务返回异常');
      }
      return data;
    } on PairRejected {
      rethrow;
    } on HandshakeException {
      throw const PairRejected('电脑身份校验失败：证书指纹不匹配（可能被拦截）');
    } on SocketException {
      throw const PairRejected('无法连接电脑：请确认两台设备在同一网络');
    } on TimeoutException {
      throw const PairRejected('连接电脑超时：请确认两台设备在同一网络');
    }
  }

  /// 提交配对请求（电脑端进入「待批准」）。
  @override
  Future<void> submit({required String deviceName}) async {
    await _post('pair', {'token': qr.token, 'device_name': deviceName});
  }

  /// 轮询取回配置：approved → 200 配置；pending → null。
  @override
  Future<PairedConfig?> claim() async {
    final data = await _post('pair/claim', {'token': qr.token});
    if (data['status'] == 'pending') return null;
    if (data['status'] != 'ok' ||
        data['shared_key'] is! String ||
        data['dialf_addr'] is! String ||
        data['computer_name'] is! String) {
      throw const PairRejected('配对服务返回异常');
    }
    final key = data['shared_key'] as String;
    if (key.isEmpty || key.length > 128) {
      throw const PairRejected('配对服务返回异常');
    }
    return PairedConfig(
      dialfAddr: data['dialf_addr'] as String,
      sharedKey: key,
      computerName: data['computer_name'] as String,
    );
  }

  /// 保存成功回执：电脑端收到回执才标配对成功。
  @override
  Future<void> receipt() async {
    await _post('pair/receipt', {'token': qr.token});
  }
}
