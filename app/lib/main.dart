import 'dart:async';

import 'package:flutter/material.dart';

import 'live_call_card.dart';
import 'service_guard.dart';
import 'setup_guide.dart';
import 'settings_page.dart';
import 'telecom.dart';

void main() {
  runApp(const DialfApp());
}

class DialfApp extends StatelessWidget {
  const DialfApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '电话助手',
      theme: ThemeData(colorSchemeSeed: Colors.blue, useMaterial3: true),
      home: const HomePage(),
    );
  }
}

/// 电脑连接状态（服务启用标记不是服务实际运行证据；连接以真实事件为准）。
enum ConnState { stopped, connecting, connected, error }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  ConnState _conn = ConnState.stopped;
  String _server = '';
  String _connectionReason = '';
  bool _serviceEnabled = false;
  bool _wiredHeadset = true;
  bool? _defaultDialer;
  bool? _audioConnected;
  bool _guideShown = false;
  String _callState = 'unknown'; // idle/active/unknown（读不到按未知）
  String _pairedComputer = '';
  StreamSubscription<Map<String, dynamic>>? _sub;
  Map<String, dynamic>? _liveCall;
  Timer? _endedTimer;
  Timer? _unknownCallTimer;
  int _callEventGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = Native.events().listen(_onEvent);
    _bootstrap();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_syncUiCall());
      unawaited(_bootstrap());
    }
  }

  Future<void> _syncUiCall() async {
    final generation = _callEventGeneration;
    final current = await Native.currentUiCall();
    if (!mounted || generation != _callEventGeneration) return;
    if (current != null) {
      _onEvent(current);
      return;
    }
    final state = await Native.currentCallState();
    if (!mounted || generation != _callEventGeneration) return;
    setState(() {
      _liveCall = state == 'idle' ? null : {'phase': 'unknown'};
      _callState = state;
    });
    _unknownCallTimer?.cancel();
    if (state != 'idle') {
      // An untracked system call has no InCallService events. Recheck until
      // Android itself reports idle or a real call event supersedes this view.
      _unknownCallTimer = Timer(const Duration(seconds: 2), () {
        if (mounted && _liveCall?['phase'] == 'unknown') {
          unawaited(_syncUiCall());
        }
      });
    }
  }

  Future<void> _bootstrap() async {
    final saved = await Native.savedConfig();
    _pairedComputer = saved['paired_computer'] ?? '';
    _server = saved['server'] ?? '';
    _serviceEnabled = await Native.isServiceEnabled();
    _wiredHeadset = await Native.getWiredHeadset();
    _defaultDialer = await Native.isDefaultDialer();
    try { _audioConnected = await Native.connectedAudioDevice(); } catch (_) { _audioConnected = null; }
    _callState = await Native.currentCallState();
    if (_serviceEnabled && _conn == ConnState.stopped) {
      _conn = ConnState.connecting; // 已启用未连接＝正在连接（不冒充已连接）
    }
    if (mounted) setState(() {});
    if (!_guideShown && await Native.needsSetupGuide() && mounted) {
      _guideShown = true;
      await _openGuide();
    }
  }

  Future<void> _openGuide() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SetupGuide()));
    if (mounted) await _bootstrap();
  }

  void _onEvent(Map<String, dynamic> e) {
    switch (e['type']) {
      case 'status':
        final connected = e['connected'] == true;
        setState(() {
          _conn = connected
              ? ConnState.connected
              : (_serviceEnabled ? ConnState.error : ConnState.stopped);
          _server = (e['server'] as String?) ?? _server;
          _connectionReason = connected ? '' : ((e['reason'] as String?) ?? '');
        });
        break;
      case 'call_state':
        setState(() {
          final s = e['state'] as String?;
          _callState = (s == 'ended') ? 'idle' : 'active';
        });
        break;
      case 'ui_call':
        _callEventGeneration++;
        _unknownCallTimer?.cancel();
        _endedTimer?.cancel();
        setState(() => _liveCall = e);
        if (e['phase'] == 'ended') {
          _endedTimer = Timer(const Duration(seconds: 3), () async {
            final state = await Native.currentCallState();
            if (!mounted || _liveCall != e) return;
            setState(() { _liveCall = null; _callState = state; });
          });
        }
        break;
    }
  }

  Future<void> _startService() async {
    await Native.startService();
    if (mounted) setState(() { _serviceEnabled = true; _conn = ConnState.connecting; });
  }

  Future<void> _fixDialerRole() async {
    if (_defaultDialer == true) {
      await Native.openDefaultAppsSettings();
    } else {
      await Native.requestDialerRole();
    }
    await _bootstrap();
  }

  Future<void> _recheckAudio() async {
    bool? audio;
    try { audio = await Native.connectedAudioDevice(); } catch (_) { audio = null; }
    if (!mounted) return;
    setState(() => _audioConnected = audio);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      audio == null ? '暂时无法读取设备状态，请检查连接'
          : audio ? '已检测到音频设备'
          : '仍未检测到有线或 USB 音频设备，请检查连接')));
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SettingsPage(onChanged: _bootstrap)),
    );
    await _bootstrap();
  }

  Future<void> _stopService() async {
    // 停止服务的影响明示；通话中保护当前通话（仅提示，不强制挂断）
    final callState = await Native.currentCallState();
    if (!mounted) return;
    final ok = await confirmStopService(context, callState);
    if (ok == true) {
      await Native.stopService();
      setState(() {
        _serviceEnabled = false;
        _conn = ConnState.stopped;
      });
    }
  }

  Future<void> _retryConnection() async {
    final state = await Native.currentCallState();
    if (!mounted) return;
    if (state != 'idle') {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('通话中或电话状态未知，暂不能重新连接')));
      return;
    }
    final result = await Native.reconnectAfterPairing();
    if (!mounted) return;
    final message = switch (result) {
      'reconnecting' => '正在尝试重新连接，请查看首页状态',
      'already_connected' => '当前连接配置未变化，请查看首页状态',
      'invalid_server' => '电脑地址无法解析，请检查连接设置',
      'deferred_call' => '通话中，暂不能重新连接',
      _ => '手机服务未运行，请先启动服务',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _sub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _endedTimer?.cancel();
    _unknownCallTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (icon, iconColor, title, subtitle) = switch (_conn) {
      ConnState.connected => (
          Icons.check_circle,
          Colors.green,
          '电脑已连接',
          _pairedComputer.isNotEmpty ? _pairedComputer : _server,
        ),
      ConnState.connecting => (
          Icons.sync,
          Colors.blue,
          '正在连接…',
          _server.isNotEmpty ? _server : '自动发现中',
        ),
      ConnState.error => (
          Icons.error_outline,
          Colors.orange,
          '连接异常',
          _connectionReason == 'key_rejected'
              ? '电脑拒绝了连接密钥，请重新扫码配对'
              : '尚未连接电脑，请检查网络和电脑服务，或重新扫码',
        ),
      ConnState.stopped => (
          Icons.stop_circle_outlined,
          Colors.grey,
          '服务未启动',
          '手机服务未运行，电脑无法使用本机电话',
        ),
    };
    final callText = switch (_callState) {
      'idle' => '空闲',
      'active' => '通话中',
      _ => '未知',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('电话助手')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_liveCall != null) ...[
          ListTile(
            leading: Icon(Icons.computer, color: iconColor),
            title: Text(_conn == ConnState.connected ? '电脑已连接' : title),
            subtitle: subtitle.isEmpty ? null : Text(subtitle),
          ),
          LiveCallCard(call: _liveCall!),
        ] else
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              Icon(icon, size: 64, color: iconColor),
              const SizedBox(height: 12),
              Text(title,
                  style: TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold, color: iconColor)),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(color: Colors.grey)),
              ],
              const SizedBox(height: 4),
              Text('手机状态：$callText',
                  style: const TextStyle(color: Colors.grey)),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        if (_liveCall == null) Card(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('通话准备', style: Theme.of(context).textTheme.titleMedium)),
                TextButton(onPressed: _bootstrap, child: const Text('刷新')),
              ]),
              const SizedBox(height: 4),
              _ReadinessItem(icon: Icons.power_settings_new_rounded,
                  title: '手机服务', value: _serviceEnabled ? '已启用' : '未启用',
                  ready: _serviceEnabled,
                  onTap: _serviceEnabled ? null : _startService),
              const Divider(height: 1, indent: 32),
              _ReadinessItem(icon: Icons.dialpad_rounded,
                  title: '默认拨号', value: _defaultDialer == null ? '检查中' :
                    _defaultDialer! ? '已设置' : '需要设置', ready: _defaultDialer,
                  onTap: _defaultDialer == null ? null : _fixDialerRole),
              const Divider(height: 1, indent: 32),
              _ReadinessItem(icon: Icons.headset_mic_outlined,
                  title: '音频设备', value: _audioConnected == null ? '暂无法识别' :
                    _audioConnected! ? '检测到设备' : '未检测到设备',
                  ready: _audioConnected == true ? null : _audioConnected,
                  detail: _wiredHeadset ? '已选有线路线；实际通话音频可在电脑端发起测试通话验证' : '已选手机听筒，实际路线需通话时确认',
                  onTap: _recheckAudio),
              if (_serviceEnabled && _conn == ConnState.error) ...[
                const SizedBox(height: 8),
                TextButton(onPressed: _retryConnection, child: const Text('重新连接')),
                TextButton(onPressed: _openSettings, child: const Text('检查连接设置或重新扫码')),
              ],
            ]),
          ),
        ),
        const SizedBox(height: 12),
        if (!_serviceEnabled && _liveCall == null) ...[
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: _startService, icon: const Icon(Icons.play_arrow), label: const Text('启动服务'))),
          const SizedBox(height: 10),
        ],
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: _openSettings,
              icon: const Icon(Icons.settings_outlined), label: const Text('连接设置'))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(onPressed: _openGuide,
              icon: const Icon(Icons.checklist), label: const Text('配置引导'))),
        ]),
        if (_serviceEnabled) TextButton.icon(onPressed: _stopService,
            icon: const Icon(Icons.stop_circle_outlined), label: const Text('停止服务')),

      ]),
    );
  }
}

class _ReadinessItem extends StatelessWidget {
  const _ReadinessItem({required this.icon, required this.title, required this.value,
    required this.ready, this.detail, this.onTap});

  final IconData icon;
  final String title;
  final String value;
  final bool? ready;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final statusColor = ready == false ? const Color(0xffad6a27)
        : ready == true ? const Color(0xff2e7d32) : const Color(0xff737983);
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 21, color: const Color(0xff747c86)),
        const SizedBox(width: 11),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w500))),
            const SizedBox(width: 8),
            Flexible(child: Text(value, textAlign: TextAlign.end,
                style: TextStyle(color: statusColor, fontSize: 13))),
          ]),
          if (detail != null) ...[
            const SizedBox(height: 3),
            Text(detail!, style: const TextStyle(fontSize: 12, color: Color(0xff858b94))),
          ],
        ])),
        if (onTap != null)
          const Padding(padding: EdgeInsets.only(left: 4, top: 1),
              child: Icon(Icons.chevron_right, size: 20, color: Color(0xff9aa0a8))),
      ]),
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8), child: content);
  }
}
