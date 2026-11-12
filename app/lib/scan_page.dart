import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import 'pairing_client.dart';
import 'pairing_flow.dart';
import 'pairing_qr.dart';
import 'telecom.dart';

/// 扫码连接：用户主动打开相机 → 识别 → 显示电脑身份并确认 →
/// 电脑批准后取回配置 → 原子写入原生私有存储 → 回执 → 成功。
/// 取消不写配置；通话中/状态未知阻止替换（保护当前通话）。
/// 流程执行与守卫在 [PairingFlow]（可全分支单测）；本页只做代次与展示。
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

enum _Phase { camera, confirm, working, failed, done }

class _ScanPageState extends State<ScanPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  late final PairingFlow _flow = PairingFlow(
    clientFactory: (qr) => PinnedPairingClient(qr),
    loadSavedConfig: Native.savedConfig,
    currentCallState: Native.currentCallState,
    requestPhonePermission: Native.requestPhoneStatePermission,
    applyConfig: Native.applyPairedConfig,
    reconnectAfterPairing: Native.reconnectAfterPairing,
  );
  _Phase _phase = _Phase.camera;
  PairingQr? _qr;
  String _error = '';
  String _detail = '';
  String _doneText = '';
  int _gen = 0; // 代次：取消/页面销毁/重新开始后旧流程一律失效
  bool _cameraDenied = false;

  @override
  void dispose() {
    _gen++; // 页面销毁：进行中的流程全部失效（不写配置）
    _controller.dispose();
    super.dispose();
  }

  Future<void> _ensureCamera() async {
    // 点击后再申请摄像头权限；拒绝提供手动配置入口
    final status = await Permission.camera.request();
    if (status.isPermanentlyDenied || status.isDenied) {
      setState(() => _cameraDenied = true);
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_phase != _Phase.camera) return;
    for (final code in capture.barcodes) {
      final raw = code.rawValue;
      if (raw == null || raw.isEmpty) continue;
      try {
        final qr = PairingQr.parse(raw);
        _controller.stop();
        setState(() {
          _qr = qr;
          _phase = _Phase.confirm;
        });
      } on PairingQrFormatException catch (e) {
        setState(() {
          _error = e.message;
          _detail = '可以重新扫码，或返回使用手动配置。';
          _phase = _Phase.failed;
        });
      }
      return;
    }
  }

  Future<void> _confirmAndPair() async {
    final qr = _qr;
    if (qr == null || _phase == _Phase.working || _flow.busy) return; // 重复提交防护
    setState(() => _phase = _Phase.working);
    final gen = ++_gen;
    unawaited(_startPairing(qr, gen));
  }

  Future<void> _startPairing(PairingQr qr, int gen) async {
    final outcome = await _flow.run(
      qr,
      cancelled: () => !mounted || gen != _gen,
    );
    if (outcome == null || !mounted || gen != _gen) return; // 失效代次不更新 UI
    if (outcome.cancelled) return; // 已被新一轮取代，其自身会更新 UI
    setState(() {
      if (outcome.saved && outcome.done) {
        _doneText = _reconnectText(outcome.reconnect);
        _phase = _Phase.done;
      } else {
        _error = outcome.message ?? '配对失败';
        _detail = outcome.saved
            ? '配置已保存但未完成配对确认：原有连接保持，可重新扫码对齐状态。'
            : '原有配置与连接保持不变。';
        _phase = _Phase.failed;
      }
    });
  }

  /// 按原生重连结果如实转述——绝不假称「已连接」。
  String _reconnectText(String reconnect) {
    switch (reconnect) {
      case 'reconnecting':
        return '连接配置已保存；已驱动手机按新配置重连电脑，连接结果以首页显示为准。';
      case 'deferred_call':
        return '连接配置已保存；当前有通话进行中，为保护通话本次不重连——通话结束后将按新配置连接。';
      case 'already_connected':
        return '连接配置已保存；手机已在新配置上连接电脑。';
      case 'invalid_server':
        return '配置已保存，但电脑地址无法解析：请在连接设置中检查地址。';
      case 'not_running':
      default:
        return '连接配置已保存；启动手机服务后将按新配置连接电脑。';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('扫码连接')),
      body: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    switch (_phase) {
      case _Phase.camera:
        return _cameraBody();
      case _Phase.confirm:
        return _confirmBody();
      case _Phase.working:
        return _workingBody();
      case _Phase.failed:
        return _failedBody();
      case _Phase.done:
        return _doneBody();
    }
  }

  Widget _cameraBody() {
    if (_cameraDenied) {
      return _centered(
        icon: Icons.photo_camera_outlined,
        title: '无法使用相机',
        child: Column(children: [
          const Text('摄像头权限被拒绝：扫码需要相机。\n可以在系统设置中授予，或返回使用手动配置。',
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(
              onPressed: openAppSettings, child: const Text('打开系统设置')),
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('返回手动配置')),
        ]),
      );
    }
    return Column(children: [
      const Padding(
        padding: EdgeInsets.all(16),
        child: Text('请扫描电脑上的配对二维码'),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: MobileScanner(
                controller: _controller, onDetect: _onDetect),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          FilledButton.tonal(
              onPressed: _ensureCamera, child: const Text('开启相机')),
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('手动配置')),
        ]),
      ),
    ]);
  }

  Widget _confirmBody() {
    final qr = _qr!;
    return _centered(
      icon: Icons.computer,
      title: '连接到这台电脑？',
      child: Column(children: [
        Text(qr.computerName.isEmpty ? '（未命名电脑）' : qr.computerName,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        Text('${qr.address}:${qr.port}',
            style: const TextStyle(color: Colors.grey)),
        const SizedBox(height: 8),
        const Text('配对码包含一次性凭据；确认后电脑端还需批准，\n手机才会保存连接配置。',
            textAlign: TextAlign.center),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: _confirmAndPair, child: const Text('确认配对')),
        TextButton(
            onPressed: () {
              _gen++; // 取消：进行中的流程失效（此时尚未开始，防御性）
              Navigator.of(context).pop();
            },
            child: const Text('取消（不写配置）')),
      ]),
    );
  }

  Widget _workingBody() {
    return _centered(
      icon: Icons.hourglass_top,
      title: '等待电脑端批准…',
      child: const Text('请在电脑端的配对页面确认本机。\n期间请勿离开同一网络。'),
    );
  }

  Widget _failedBody() {
    return _centered(
      icon: Icons.warning_amber_rounded,
      iconColor: Colors.orange,
      title: _error.isEmpty ? '配对失败' : _error,
      child: Column(children: [
        if (_detail.isNotEmpty)
          Text(_detail, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: () => setState(() {
                  _phase = _Phase.camera;
                  _error = '';
                  _detail = '';
                  _qr = null;
                  _controller.start();
                }),
            child: const Text('重新扫码')),
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('返回手动配置')),
      ]),
    );
  }

  Widget _doneBody() {
    return _centered(
      icon: Icons.check_circle_outline,
      iconColor: Colors.green,
      title: '配对成功',
      child: Column(children: [
        Text(_doneText, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('完成')),
      ]),
    );
  }

  Widget _centered({
    required IconData icon,
    Color? iconColor,
    required String title,
    required Widget child,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 56, color: iconColor ?? Theme.of(context).colorScheme.primary),
          const SizedBox(height: 16),
          Text(title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              textAlign: TextAlign.center),
          const SizedBox(height: 12),
          child,
        ]),
      ),
    );
  }
}
