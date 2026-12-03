import 'package:flutter/material.dart';

import 'scan_page.dart';
import 'service_guard.dart';
import 'telecom.dart';

/// 连接设置：已配对电脑、重新扫码、手动地址、默认遮蔽的密钥、
/// 音频路线与服务设置。保存时机与重连影响明示，密钥不显示在日志/截图说明。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.onChanged});

  /// 配置发生变化（密钥/地址/开关）时回调，供首页刷新状态。
  final VoidCallback onChanged;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with WidgetsBindingObserver {
  final _id = TextEditingController();
  final _name = TextEditingController();
  final _key = TextEditingController();
  final _addr = TextEditingController();

  bool _loaded = false;
  bool _keyVisible = false;
  bool _wiredHeadset = true;
  bool _keepRunning = true;
  bool _enabled = false;
  bool _isDefaultDialer = false;
  String _pairedComputer = '';
  String _serverNow = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshDialer();
  }

  Future<void> _refreshDialer() async {
    final value = await Native.isDefaultDialer();
    if (mounted) setState(() => _isDefaultDialer = value);
    widget.onChanged();
  }

  Future<void> _bootstrap() async {
    final saved = await Native.savedConfig();
    _id.text = saved['device_id'] ?? '';
    _name.text = saved['name'] ?? '';
    _key.text = saved['key'] ?? '';
    _addr.text = saved['server'] ?? '';
    _pairedComputer = saved['paired_computer'] ?? '';
    _serverNow = saved['server'] ?? '';
    _wiredHeadset = await Native.getWiredHeadset();
    _keepRunning = await Native.getKeepRunning();
    _enabled = await Native.isServiceEnabled();
    _isDefaultDialer = await Native.isDefaultDialer();
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _openScan() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ScanPage()),
    );
    if (done == true) {
      widget.onChanged();
      await _bootstrap(); // 配对写入后重读真实配置
    }
  }

  Future<void> _saveManual() async {
    await Native.saveConfig(
      deviceId: _id.text.trim(),
      name: _name.text.trim(),
      key: _key.text, // 留空时原生保留已存密钥（mergedKey），不会因此解绑
      server: _addr.text.trim(),
    );
    widget.onChanged();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('已保存：手机端按 Stop / Start 重新连接后生效'),
      ));
    }
  }

  Future<void> _toggleService(bool v) async {
    // 与首页一致的保护语义：通话中/状态未知时明示影响并确认（R5）
    if (!v) {
      final callState = await Native.currentCallState();
      if (!mounted) return;
      final ok = await confirmStopService(context, callState);
      if (!ok) return; // 用户取消：开关保持原状
    }
    if (v) {
      await Native.startService();
    } else {
      await Native.stopService();
    }
    setState(() => _enabled = v);
    widget.onChanged();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _id.dispose();
    _name.dispose();
    _key.dispose();
    _addr.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pairedText = _pairedComputer.isNotEmpty
        ? _pairedComputer
        : (_serverNow.isNotEmpty ? _serverNow : '自动发现（mDNS）');
    return Scaffold(
      appBar: AppBar(title: const Text('连接设置')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              ListTile(
                leading: const Icon(Icons.computer),
                title: const Text('配对的电脑'),
                subtitle: Text(pairedText),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: const Text('扫描二维码'),
                subtitle: const Text('重新与电脑配对（会替换密钥与地址）'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openScan,
              ),
              ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('电脑地址'),
                subtitle: Text(_serverNow.isEmpty ? '留空自动发现（mDNS）' : _serverNow),
              ),
              const Divider(),
              SwitchListTile(
                secondary: const Icon(Icons.headset_mic),
                title: const Text('音频路线'),
                subtitle: Text(_wiredHeadset
                    ? '有线耳机（已设置）——实际路由在通话时生效'
                    : '手机听筒——实际路由在通话时生效'),
                value: _wiredHeadset,
                onChanged: (v) async {
                  await Native.setWiredHeadset(v);
                  setState(() => _wiredHeadset = v);
                  widget.onChanged();
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.play_circle_outline),
                title: const Text('运行手机服务'),
                subtitle: Text(_enabled ? '已启用' : '未启用'),
                value: _enabled,
                onChanged: _toggleService,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.lock_clock),
                title: const Text('保持运行'),
                subtitle: const Text('开机/切网/划掉后自动恢复（建议保持开启）'),
                value: _keepRunning,
                onChanged: (v) async {
                  await Native.setKeepRunning(v);
                  setState(() => _keepRunning = v);
                },
              ),
              ListTile(
                leading: Icon(
                  _isDefaultDialer ? Icons.verified : Icons.warning_amber,
                  color: _isDefaultDialer ? Colors.green : Colors.orange,
                ),
                title: Text(_isDefaultDialer ? '默认拨号角色已授予' : '未授予默认拨号角色'),
                subtitle: const Text('电话能力需要默认拨号权限，可在系统设置中更换'),
                trailing: TextButton(
                  onPressed: () async {
                    if (_isDefaultDialer) {
                      await Native.openDefaultAppsSettings();
                    } else {
                      await Native.requestDialerRole();
                    }
                  },
                  child: Text(_isDefaultDialer ? '更换' : '去设置'),
                ),
              ),
              const Divider(),
              ExpansionTile(
                title: const Text('高级设置'),
                subtitle: const Text('设备信息、电脑地址和共享密钥'),
                children: [Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(children: [
                  TextField(
                    controller: _id,
                    decoration: const InputDecoration(labelText: '设备 ID'),
                  ),
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: '设备名称'),
                  ),
                  TextField(
                    controller: _addr,
                    decoration: const InputDecoration(
                      labelText: '电脑地址（留空自动发现）',
                      hintText: '例如 192.168.1.5:8765',
                    ),
                  ),
                  TextField(
                    controller: _key,
                    obscureText: !_keyVisible,
                    // 遮蔽显示；可切换明文核对。留空保存＝保留已存密钥。
                    decoration: InputDecoration(
                      labelText: '共享密钥（留空保留现有密钥）',
                      suffixIcon: IconButton(
                        icon: Icon(
                            _keyVisible ? Icons.visibility_off : Icons.visibility),
                        onPressed: () =>
                            setState(() => _keyVisible = !_keyVisible),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '手动修改后按「保存」生效；已保存的配置会保留，无需每次填写。'
                    '共享密钥默认遮蔽显示，可手动输入更新或通过扫码配对替换。',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                      onPressed: _saveManual, child: const Text('保存')),
                ])),
                ],
              ),
            ]),
    );
  }
}
