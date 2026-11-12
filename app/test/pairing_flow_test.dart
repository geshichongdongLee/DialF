// PairingFlow 全分支单测（Codex 首轮验收 R3）：代次/取消守卫、迟到成功不写、
// 写入前瞬间重查通话状态、重复提交防护、原生写入门拒绝、回执失败不冒充成功。
// 全部使用假传输/假回调，无网络、无真实密钥。

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:dialf_phone/pairing_client.dart';
import 'package:dialf_phone/pairing_flow.dart';
import 'package:dialf_phone/pairing_qr.dart';

class _FakeTransport implements PairingTransport {
  final List<PairedConfig?> claimResults;
  final List<Future<void> Function()> onClaim;
  Object? claimThrows;
  bool receiptThrows = false;
  int receipts = 0;
  int submits = 0;
  bool closed = false;

  _FakeTransport({List<PairedConfig?>? claimResults, List<Future<void> Function()>? onClaim})
      : claimResults = claimResults ?? [],
        onClaim = onClaim ?? [];

  @override
  void close() => closed = true;

  @override
  Future<PairedConfig?> claim() async {
    if (claimThrows != null) throw claimThrows!;
    if (onClaim.isNotEmpty) {
      await onClaim.removeAt(0)();
    }
    if (claimResults.isEmpty) return null;
    return claimResults.removeAt(0);
  }

  @override
  Future<void> receipt() async {
    receipts++;
    if (receiptThrows) {
      throw const PairRejected('配对服务返回异常');
    }
  }

  @override
  Future<void> submit({required String deviceName}) async => submits++;
}

const _key = 'fake-key-0001';
const _config = PairedConfig(
  dialfAddr: '192.168.1.5:8765',
  sharedKey: _key,
  computerName: '测试电脑',
);

PairingQr _qr({int ttlSeconds = 60}) => PairingQr(
      address: '192.168.1.5',
      port: 8443,
      certFingerprint: 'a' * 64,
      token: 'b' * 64,
      expiresAtEpoch: DateTime.now().millisecondsSinceEpoch ~/ 1000 + ttlSeconds,
      computerName: '测试电脑',
    );

class _Harness {
  _FakeTransport? transport;
  String callState = 'idle';
  bool permissionGranted = true;
  int permissionRequests = 0;
  String writeResult = 'saved';
  final writes = <Map<String, String>>[];
  String reconnect = 'reconnecting';
  bool cancelledFlag = false;
  final claimResults = <PairedConfig?>[];
  final onClaimHooks = <Future<void> Function()>[];

  late final flow = PairingFlow(
    clientFactory: (qr) =>
        transport = _FakeTransport(claimResults: claimResults, onClaim: onClaimHooks),
    loadSavedConfig: () async => {'name': 'K50'},
    currentCallState: () async => callState,
    requestPhonePermission: () async {
      permissionRequests++;
      if (permissionGranted) callState = 'idle'; // 授权后可取得系统级证据
      return permissionGranted;
    },
    applyConfig: ({required key, required server, required computerName}) async {
      writes.add({'key': key, 'server': server, 'computer': computerName});
      return writeResult;
    },
    reconnectAfterPairing: () async => reconnect,
    pollInterval: Duration.zero,
  );
}

PairingFlow _flowWith(
  _FakeTransport t, {
  String callState = 'idle',
  String writeResult = 'saved',
  void Function(Map<String, String>)? onWrite,
  String reconnect = 'reconnecting',
}) =>
    PairingFlow(
      clientFactory: (qr) => t,
      loadSavedConfig: () async => {'name': 'K50'},
      currentCallState: () async => callState,
      requestPhonePermission: () async => true,
      applyConfig: ({required key, required server, required computerName}) async {
        onWrite?.call({'key': key, 'server': server, 'computer': computerName});
        return writeResult;
      },
      reconnectAfterPairing: () async => reconnect,
      pollInterval: Duration.zero,
    );

void main() {
  test('正常成功：空闲→提交→批准→写入→回执→重连结果如实返回', () async {
    final h = _Harness()..claimResults.addAll([null, _config]);
    final outcome = (await h.flow.run(_qr(), cancelled: () => h.cancelledFlag))!;
    expect(outcome.saved, isTrue);
    expect(outcome.done, isTrue);
    expect(outcome.cancelled, isFalse);
    expect(outcome.message, isNull);
    expect(outcome.reconnect, 'reconnecting');
    expect(h.writes.single['key'], _key);
    expect(h.transport!.closed, isTrue, reason: '客户端必须在 finally 关闭');
  });

  test('提交前通话中：阻止且不提交不写入', () async {
    final h = _Harness()..callState = 'active';
    final outcome = (await h.flow.run(_qr(), cancelled: () => h.cancelledFlag))!;
    expect(outcome.saved, isFalse);
    expect(outcome.message, contains('通话进行中'));
    expect(h.transport!.submits, 0, reason: '未提交配对请求');
    expect(h.writes, isEmpty);
  });

  test('unknown → 请求权限→授权→重查空闲→继续成功；拒绝→按未知阻止', () async {
    final h1 = _Harness()
      ..callState = 'unknown'
      ..claimResults.add(_config);
    final ok = (await h1.flow.run(_qr(), cancelled: () => h1.cancelledFlag))!;
    expect(ok.saved, isTrue);
    expect(h1.permissionRequests, 1);

    final h2 = _Harness()
      ..callState = 'unknown'
      ..permissionGranted = false;
    final blocked = (await h2.flow.run(_qr(), cancelled: () => h2.cancelledFlag))!;
    expect(blocked.saved, isFalse);
    expect(blocked.message, contains('无法确认通话状态'));
    expect(h2.writes, isEmpty);
  });

  test('迟到成功：claim 返回配置的同时流程已被取消——绝不写配置', () async {
    final h = _Harness()..claimResults.add(_config);
    h.onClaimHooks.add(() async => h.cancelledFlag = true); // claim 期间页面销毁/取消
    final outcome = (await h.flow.run(_qr(), cancelled: () => h.cancelledFlag))!;
    expect(outcome.cancelled, isTrue);
    expect(h.writes, isEmpty, reason: '取消即丢弃，不写');
    expect(h.transport!.closed, isTrue);
  });

  test('页面销毁：轮询中取消→cancelled 且无写入，客户端关闭', () async {
    final h = _Harness()..claimResults.add(_config);
    var destroyed = false;
    h.onClaimHooks.add(() async => destroyed = true); // 第一次 claim 后模拟页面销毁
    final outcome = (await h.flow.run(_qr(), cancelled: () => destroyed))!;
    expect(outcome.cancelled, isTrue);
    expect(h.writes, isEmpty);
    expect(h.transport!.closed, isTrue);
  });

  test('写入前瞬间重查：批准与写入之间来电→阻止替换且不写', () async {
    final h = _Harness()..claimResults.add(_config);
    h.onClaimHooks.add(() async => h.callState = 'active'); // claim 时来电话
    final outcome = (await h.flow.run(_qr(), cancelled: () => h.cancelledFlag))!;
    expect(outcome.saved, isFalse);
    expect(outcome.message, contains('通话进行中'));
    expect(h.writes, isEmpty);
  });

  test('原生写入门拒绝（blocked_call/invalid_key/commit_failed）不报成功', () async {
    for (final result in const ['blocked_call', 'invalid_key', 'commit_failed']) {
      final writes = <Map<String, String>>[];
      final t = _FakeTransport(claimResults: [_config]);
      final flow = _flowWith(t, writeResult: result, onWrite: writes.add);
      final outcome = (await flow.run(_qr(), cancelled: () => false))!;
      expect(outcome.saved, isFalse, reason: result);
      expect(outcome.message, isNotNull, reason: result);
    }
  });

  test('回执失败：如实 saved=true done=false 并提示重新扫码', () async {
    final writes = <Map<String, String>>[];
    final t = _FakeTransport(claimResults: [_config])..receiptThrows = true;
    final flow = _flowWith(t, onWrite: writes.add, reconnect: 'not_running');
    final outcome = (await flow.run(_qr(), cancelled: () => false))!;
    expect(outcome.saved, isTrue);
    expect(outcome.done, isFalse);
    expect(outcome.message, contains('重新扫码'));
    expect(outcome.reconnect, 'not_running');
    expect(writes.single['key'], _key);
  });

  test('重复提交：进行中再次 run 返回 null', () async {
    final gate = Completer<void>();
    // 第一次 claim 挂在 gate；释放后第二次 claim 返回配置让流程正常收敛
    final t = _FakeTransport(claimResults: [null, _config], onClaim: [() => gate.future]);
    final flow = _flowWith(t);
    final first = flow.run(_qr(), cancelled: () => false);
    await Future<void>.delayed(Duration.zero); // 让流程进入进行中
    expect(flow.busy, isTrue);
    final second = await flow.run(_qr(), cancelled: () => false);
    expect(second, isNull, reason: '重复提交防护');
    gate.complete();
    final outcome = await first;
    expect(outcome, isNotNull);
    expect(outcome!.saved, isTrue);
  });

  test('claim 抛 PairRejected（过期/冲突）：失败且不写', () async {
    final writes = <Map<String, String>>[];
    final t = _FakeTransport()
      ..claimThrows = const PairRejected('配对码已过期或被取消，请重新扫码');
    final flow = _flowWith(t, onWrite: writes.add);
    final outcome = (await flow.run(_qr(), cancelled: () => false))!;
    expect(outcome.saved, isFalse);
    expect(outcome.message, contains('过期'));
    expect(writes, isEmpty);
  });

  test('批准窗口内超时未获批准：明确失败', () async {
    final t = _FakeTransport(); // claim 恒 null
    final flow = _flowWith(t);
    final outcome = (await flow.run(_qr(ttlSeconds: -1), cancelled: () => false))!;
    expect(outcome.saved, isFalse);
    expect(outcome.message, contains('未获电脑批准'));
  });
}
