// 跨语言联合测试工具（由 backend/tests/test_pairing_joint.py 以子进程驱动）：
// 从 stdin 读一行 JSON {"payload": <二维码内容>, "out": <写入目标文件>}，
// 用真实 PairingQr.parse + PinnedPairingClient（SHA-256 pin）对真实 Python
// TLS 配对服务走 提交→轮询→取回→写入(文件)→回执 全链路。
// 密钥只写入 out 文件，绝不打印到 stdout/stderr；结果只输出步骤状态行。
//
// 退出码：0=全链路完成；2=流程失败（PairRejected）；1=其他错误。
import 'dart:convert';
import 'dart:io';

import 'package:dialf_phone/pairing_client.dart';
import 'package:dialf_phone/pairing_qr.dart';

void _emit(Map<String, dynamic> obj) {
  stdout.writeln(jsonEncode(obj));
  stdout.flush();
}

Future<void> main() async {
  final line = stdin.readLineSync();
  if (line == null) {
    stderr.writeln('missing stdin payload');
    exit(1);
  }
  Map<String, dynamic> input;
  try {
    input = jsonDecode(line) as Map<String, dynamic>;
  } catch (_) {
    stderr.writeln('bad stdin payload');
    exit(1);
  }
  final payload = input['payload'] as String?;
  final outPath = input['out'] as String?;
  if (payload == null || outPath == null) {
    stderr.writeln('stdin 需要 payload 与 out');
    exit(1);
  }
  try {
    final qr = PairingQr.parse(payload);
    final client = PinnedPairingClient(qr);
    try {
      await client.submit(deviceName: 'joint-test-device');
      _emit({'step': 'submitted'});
      PairedConfig? config;
      final deadline =
          DateTime.fromMillisecondsSinceEpoch(qr.expiresAtEpoch * 1000);
      while (DateTime.now().isBefore(deadline)) {
        config = await client.claim();
        if (config != null) break;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      if (config == null) {
        _emit({'step': 'failed', 'message': '未获电脑批准'});
        exit(2);
      }
      // 模拟原生写入边界：密钥只落目标文件（0600），不进 stdout/stderr
      final f = File(outPath);
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({
        'dialf_addr': config.dialfAddr,
        'shared_key': config.sharedKey,
        'computer_name': config.computerName,
      }), mode: FileMode.write, flush: true);
      await Process.run('chmod', ['600', outPath]);
      await client.receipt();
      _emit({'step': 'done', 'saved': true});
      exit(0);
    } finally {
      client.close();
    }
  } on PairingQrFormatException catch (e) {
    _emit({'step': 'failed', 'message': e.message});
    exit(2);
  } on PairRejected catch (e) {
    _emit({'step': 'failed', 'message': e.message});
    exit(2);
  }
}
