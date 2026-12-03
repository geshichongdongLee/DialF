import 'package:flutter/material.dart';
import 'scan_page.dart';
import 'telecom.dart';

class SetupGuide extends StatefulWidget {
  const SetupGuide({super.key});
  @override
  State<SetupGuide> createState() => _SetupGuideState();
}

class _SetupGuideState extends State<SetupGuide> with WidgetsBindingObserver {
  int _step = 0;
  bool? _dialer;
  bool? _audio;
  bool _hasAddress = false;
  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final config = await Native.savedConfig();
    final dialer = await Native.isDefaultDialer();
    final enabled = await Native.isServiceEnabled();
    bool? audio;
    try { audio = await Native.connectedAudioDevice(); } catch (_) { audio = null; }
    if (!mounted) return;
    setState(() {
      _hasAddress = (config['paired_computer'] ?? '').isNotEmpty || (config['server'] ?? '').isNotEmpty;
      _dialer = dialer;
      _audio = audio;
      _enabled = enabled;
    });
  }

  Future<void> _finish() async {
    await Native.markSetupGuideSeen();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final steps = <({String title, String description, String action, Future<void> Function() run, bool done})>[
      (title: '连接电脑', description: _hasAddress ? '已保存电脑信息，连接状态请在首页查看。' : '在电脑上打开配对二维码，用手机扫码。', action: '扫描二维码', done: _hasAddress, run: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ScanPage()));
        await _refresh();
      }),
      (title: '设置电话权限', description: _dialer == true ? '已设为默认电话应用。' : '请在系统提示中选择电话助手。', action: '设置默认电话应用', done: _dialer == true, run: () async { await Native.requestDialerRole(); }),
      (title: '检查音频设备', description: _audio == null ? '暂时无法读取设备状态，请检查连接。' : _audio! ? '系统检测到有线或 USB 音频设备，实际通话音频仍需测试。' : '暂未检测到有线或 USB 音频设备，请检查连接。', action: '重新检测', done: _audio == true, run: _refresh),
      (title: '启动手机服务', description: _enabled ? '手机服务已启用，连接结果请在首页查看。' : '启动后手机会尝试连接电脑。', action: '启动服务', done: _enabled, run: () async { await Native.startService(); await _refresh(); }),
    ];
    final current = steps[_step];
    return Scaffold(
      appBar: AppBar(title: const Text('连接准备')),
      body: SafeArea(child: Padding(padding: const EdgeInsets.all(24), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('第 ${_step + 1} / ${steps.length} 步', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 12), LinearProgressIndicator(value: (_step + 1) / steps.length),
          const SizedBox(height: 36), Row(children: [
            Flexible(child: Text(current.title, style: Theme.of(context).textTheme.headlineSmall)),
            if (current.done) ...[
              const SizedBox(width: 8),
              const Icon(Icons.check_circle, color: Colors.green, size: 26),
            ],
          ]),
          const SizedBox(height: 16), Text(current.description, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 24), FilledButton.tonal(onPressed: current.run, child: Text(current.action)),
          const Spacer(), Row(children: [
            if (_step > 0) TextButton(onPressed: () => setState(() => _step--), child: const Text('上一步')),
            const Spacer(), TextButton(onPressed: _finish, child: const Text('稍后设置')),
            FilledButton(onPressed: _step == steps.length - 1 ? _finish : () => setState(() => _step++), child: Text(_step == steps.length - 1 ? '完成' : '下一步')),
          ]),
        ],
      ))),
    );
  }
}
