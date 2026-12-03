import 'dart:async';

import 'package:flutter/material.dart';

import 'live_call_card.dart';
import 'service_guard.dart';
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
      title: '面试电话助手',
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
  bool _serviceEnabled = false;
  bool _wiredHeadset = true;
  bool? _defaultDialer;
  String _callState = 'unknown'; // idle/active/unknown（读不到按未知）
  String _pairedComputer = '';
  StreamSubscription<Map<String, dynamic>>? _sub;
  Map<String, dynamic>? _liveCall;
  Timer? _endedTimer;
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
  }

  Future<void> _bootstrap() async {
    final saved = await Native.savedConfig();
    _pairedComputer = saved['paired_computer'] ?? '';
    _server = saved['server'] ?? '';
    _serviceEnabled = await Native.isServiceEnabled();
    _wiredHeadset = await Native.getWiredHeadset();
    _defaultDialer = await Native.isDefaultDialer();
    _callState = await Native.currentCallState();
    if (_serviceEnabled && _conn == ConnState.stopped) {
      _conn = ConnState.connecting; // 已启用未连接＝正在连接（不冒充已连接）
    }
    if (mounted) setState(() {});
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

  @override
  void dispose() {
    _sub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _endedTimer?.cancel();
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
          '手机无法连接电脑：请检查两台设备在同一网络',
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
      appBar: AppBar(title: const Text('面试电话助手')),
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
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_conn == ConnState.connected && _defaultDialer == true
                  ? '连接和拨号权限已就绪'
                  : '面试准备检查',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(_conn == ConnState.connected ? '✓ 电脑已连接' : '○ 电脑尚未连接'),
              Text(_serviceEnabled ? '✓ 已启用手机服务' : '○ 请启动手机服务'),
              Text(_defaultDialer == null ? '○ 正在检查拨号权限' :
                  _defaultDialer! ? '✓ 默认拨号权限已授予' : '○ 请设置默认拨号应用'),
              const Text('○ 音频实际路线需在通话时确认'),
              if (!_serviceEnabled || _defaultDialer != true || _conn != ConnState.connected)
                TextButton(onPressed: _openSettings, child: const Text('检查连接和权限')),
            ]),
          ),
        ),
        ListTile(
          leading: Icon(
            _serviceEnabled ? Icons.play_circle : Icons.stop_circle_outlined,
            color: _serviceEnabled ? Colors.green : Colors.grey,
          ),
          title: const Text('手机服务'),
          subtitle: Text(_serviceEnabled ? '运行中' : '未启动'),
        ),
        ListTile(
          leading: Icon(Icons.headset_mic,
              color: _wiredHeadset ? Colors.green : Colors.grey),
          title: const Text('音频路线'),
          subtitle: Text(_wiredHeadset
              ? '有线耳机（已设置）——实际路由在通话时生效'
              : '手机听筒——实际路由在通话时生效'),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _openSettings,
          icon: const Icon(Icons.settings),
          label: const Text('连接设置'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _serviceEnabled ? _stopService : null,
          icon: const Icon(Icons.stop_circle_outlined),
          label: const Text('停止服务'),
        ),
        if (!_serviceEnabled) ...[
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: () async {
              await Native.startService();
              setState(() {
                _serviceEnabled = true;
                _conn = ConnState.connecting;
              });
            },
            icon: const Icon(Icons.play_arrow),
            label: const Text('启动服务'),
          ),
        ],
      ]),
    );
  }
}
