import 'pairing_client.dart';
import 'pairing_qr.dart';

/// 配对流程结果。密钥绝不进入 message/日志；saved 只反映真实写入状态。
class PairOutcome {
  /// 配置是否已写入原生存储（一旦写入，即使后续取消也如实为 true）。
  final bool saved;

  /// 全流程完成（保存回执已送达电脑）。
  final bool done;

  /// 代次失效/页面销毁——静默中止；调用方不得据此更新 UI（新一轮已在跑）。
  final bool cancelled;

  /// 失败/阻止原因（用户可读；成功或取消为 null）。
  final String? message;

  /// saved 时的可观察重连结果：reconnecting / deferred_call / not_running /
  /// already_connected / invalid_server。UI 按真实值转述，不假称已连接。
  final String reconnect;

  const PairOutcome({
    required this.saved,
    required this.done,
    required this.cancelled,
    this.message,
    this.reconnect = '',
  });
}

/// 配对执行流程（从扫码页抽出为纯 Dart 控制器，可全分支单测）。
///
/// 安全语义（Codex 首轮验收 R3）：
/// - 代次/取消守卫贯穿全部异步步骤：`cancelled()` 在每个 await 边界后复查，
///   失效后绝不写配置（迟到成功也丢弃）；
/// - 写入前瞬间重查通话状态（提交后可能来电）；
/// - 原生写入边界本身再校验一次（返回值非 "saved" 一律不报成功）；
/// - 配置一旦写入，回执仍会送达（告知电脑关闭会话），结果如实带 saved=true；
/// - 网络客户端在 finally 中关闭，中止即停轮询。
class PairingFlow {
  final PairingTransport Function(PairingQr qr) clientFactory;
  final Future<Map<String, String>> Function() loadSavedConfig;
  final Future<String> Function() currentCallState;

  /// 通话状态不可证实时请求系统级证据（READ_PHONE_STATE）；返回是否已授权。
  final Future<bool> Function() requestPhonePermission;
  final Future<String> Function({
    required String key,
    required String server,
    required String computerName,
  }) applyConfig;
  final Future<String> Function() reconnectAfterPairing;
  final Duration pollInterval;

  Future<PairOutcome>? _inFlight;
  bool get busy => _inFlight != null;

  PairingFlow({
    required this.clientFactory,
    required this.loadSavedConfig,
    required this.currentCallState,
    required this.requestPhonePermission,
    required this.applyConfig,
    required this.reconnectAfterPairing,
    this.pollInterval = const Duration(seconds: 2),
  });

  static const _blockActive =
      '当前有通话进行中：为保护通话，配对替换已阻止。请通话结束后重试。';
  static const _blockUnknown =
      '暂时无法确认通话状态：为保护通话，配对替换已阻止。请稍后重试。';

  /// 重复提交防护：进行中再次调用返回 null（UI 不应出现，防御性兜底）。
  Future<PairOutcome?> run(PairingQr qr, {required bool Function() cancelled}) {
    if (_inFlight != null) return Future.value(null);
    final f = _run(qr, cancelled: cancelled);
    _inFlight = f;
    return f.whenComplete(() => _inFlight = null);
  }

  Future<PairOutcome> _run(
    PairingQr qr, {
    required bool Function() cancelled,
  }) async {
    final client = clientFactory(qr);
    try {
      // 1. 通话保护（提交前）：不证实为空闲不进入配对
      var callState = await currentCallState();
      if (callState == 'unknown' && !cancelled()) {
        // 给一个获取系统级证据的机会；拒绝则如实保持 unknown
        if (await requestPhonePermission()) {
          callState = await currentCallState();
        }
      }
      if (cancelled()) return const PairOutcome(saved: false, done: false, cancelled: true);
      if (callState != 'idle') {
        return PairOutcome(
          saved: false,
          done: false,
          cancelled: false,
          message: callState == 'active' ? _blockActive : _blockUnknown,
        );
      }
      // 2. 提交配对请求（电脑端进入待批准）
      final saved = await loadSavedConfig();
      await client.submit(deviceName: saved['name']?.isNotEmpty == true ? saved['name']! : '手机');
      // 3. 等待电脑端批准（会话有效期内轮询）
      PairedConfig? config;
      final deadline =
          DateTime.fromMillisecondsSinceEpoch(qr.expiresAtEpoch * 1000);
      while (DateTime.now().isBefore(deadline)) {
        if (cancelled()) {
          return const PairOutcome(saved: false, done: false, cancelled: true);
        }
        config = await client.claim();
        if (config != null) break;
        await Future.delayed(pollInterval);
      }
      // 迟到成功：claim 已返回但流程已失效——绝不写配置
      if (cancelled()) {
        return const PairOutcome(saved: false, done: false, cancelled: true);
      }
      if (config == null) {
        return const PairOutcome(
          saved: false,
          done: false,
          cancelled: false,
          message: '配对码已过期且未获电脑批准：请重新扫码',
        );
      }
      // 4. 写入前瞬间重查通话状态（提交与批准之间可能来电）
      callState = await currentCallState();
      if (cancelled()) {
        return const PairOutcome(saved: false, done: false, cancelled: true);
      }
      if (callState != 'idle') {
        return PairOutcome(
          saved: false,
          done: false,
          cancelled: false,
          message: callState == 'active' ? _blockActive : _blockUnknown,
        );
      }
      // 5. 写入（原生边界本身还会再校验一次通话状态）
      final write = await applyConfig(
        key: config.sharedKey,
        server: config.dialfAddr,
        computerName: config.computerName,
      );
      if (write == 'blocked_call') {
        return const PairOutcome(
          saved: false,
          done: false,
          cancelled: false,
          message: _blockActive,
        );
      }
      if (write != 'saved') {
        return const PairOutcome(
          saved: false,
          done: false,
          cancelled: false,
          message: '配置保存失败：请重试扫码配对',
        );
      }
      // 6. 回执：配置已写入，即使流程已被取消也要告知电脑关闭会话
      var receiptOk = true;
      try {
        await client.receipt();
      } on PairRejected {
        receiptOk = false;
      }
      // 7. 可观察重连（真实结果，UI 不假称已连接）
      final reconnect = await reconnectAfterPairing();
      return PairOutcome(
        saved: true,
        done: receiptOk,
        cancelled: false,
        message: receiptOk
            ? null
            : '配置已保存，但回执未送达电脑：请重新扫码完成配对',
        reconnect: reconnect,
      );
    } on PairRejected catch (e) {
      return PairOutcome(
        saved: false,
        done: false,
        cancelled: false,
        message: e.message,
      );
    } finally {
      client.close();
    }
  }
}
