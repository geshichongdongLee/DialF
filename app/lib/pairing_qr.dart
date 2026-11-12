import 'dart:convert';

/// 配对二维码负载（协议 v1）：电脑端生成的结构化数据，含局域网地址、
/// 临时 TLS 端口、证书 SHA-256 指纹、一次性 token、过期时间与显示名。
/// 不含 shared key。内容视为秘密：不打印、不落盘、不进日志。
class PairingQr {
  final String address;
  final int port;
  final String certFingerprint;
  final String token;
  final int expiresAtEpoch;
  final String computerName;

  const PairingQr({
    required this.address,
    required this.port,
    required this.certFingerprint,
    required this.token,
    required this.expiresAtEpoch,
    required this.computerName,
  });

  bool get isExpired =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000 >= expiresAtEpoch;

  static const _badInput = '不是有效的配对码';
  static const _expired = '配对码已过期，请在电脑端重新生成';

  /// 严格解析：版本/字段/类型/长度/地址形态全部校验，失败抛
  /// [PairingQrFormatException]（message 面向用户，不含原始内容）。
  static PairingQr parse(String raw) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw const PairingQrFormatException(_badInput);
    }
    if (decoded is! Map) throw const PairingQrFormatException(_badInput);
    final v = decoded['v'];
    if (v != 1) {
      throw const PairingQrFormatException('配对码版本不受支持，请升级手机端或重新生成');
    }
    final addr = decoded['addr'];
    final port = decoded['port'];
    final fp = decoded['fp'];
    final token = decoded['token'];
    final exp = decoded['exp'];
    final name = decoded['name'] ?? '';
    if (addr is! String || !_validLanIpv4(addr)) {
      throw const PairingQrFormatException('配对码中的电脑地址不可信');
    }
    if (port is! int || port <= 1024 || port > 65535) {
      throw const PairingQrFormatException(_badInput);
    }
    if (fp is! String || fp.length != 64 || !_isHex(fp)) {
      throw const PairingQrFormatException(_badInput);
    }
    if (token is! String || token.length < 16 || token.length > 128 || !_isHex(token)) {
      throw const PairingQrFormatException(_badInput);
    }
    if (exp is! int) throw const PairingQrFormatException(_badInput);
    if (name is! String || name.length > 64) {
      throw const PairingQrFormatException(_badInput);
    }
    final qr = PairingQr(
      address: addr,
      port: port,
      certFingerprint: fp.toLowerCase(),
      token: token,
      expiresAtEpoch: exp,
      computerName: name,
    );
    if (qr.isExpired) throw const PairingQrFormatException(_expired);
    return qr;
  }

  /// 只允许局域网私网 IPv4：拒绝 loopback/链路本地/组播/未指定/域名/公网。
  static bool _validLanIpv4(String addr) {
    final parts = addr.split('.');
    if (parts.length != 4) return false;
    final nums = <int>[];
    for (final p in parts) {
      if (p.isEmpty || p.length > 3 || int.tryParse(p) == null) return false;
      final n = int.parse(p);
      if (n < 0 || n > 255) return false;
      if (p.length > 1 && p.startsWith('0')) return false; // 拒绝前导零歧义
      nums.add(n);
    }
    final a = nums[0], b = nums[1];
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    return false;
  }

  static bool _isHex(String s) =>
      RegExp(r'^[0-9a-fA-F]+$').hasMatch(s) && s.length.isEven;
}

class PairingQrFormatException implements Exception {
  final String message;
  const PairingQrFormatException(this.message);
  @override
  String toString() => message;
}
