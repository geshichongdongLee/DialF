import 'package:flutter/services.dart';

/// Bridge to the native side. The control plane (WebSocket + telephony) runs in the
/// Android foreground service; this just configures it, controls start/stop, requests the
/// dialer role, and receives status/events for display.
class Native {
  static const MethodChannel _m = MethodChannel('dialf/telecom');
  static const EventChannel _e = EventChannel('dialf/events');

  static Future<bool?> connectedAudioDevice() =>
      _m.invokeMethod<bool>('getConnectedAudioDevice');
  static Future<bool> needsSetupGuide() async =>
      (await _m.invokeMethod<bool>('needsSetupGuide')) ?? false;
  static Future<void> markSetupGuideSeen() => _m.invokeMethod('markSetupGuideSeen');
  static Stream<Map<String, dynamic>>? _events;

  /// Status + call/SMS/dialer-role events emitted by the native side.
  static Stream<Map<String, dynamic>> events() {
    _events ??= _e
        .receiveBroadcastStream()
        .map((e) => Map<String, dynamic>.from(e as Map));
    return _events!;
  }

  /// The config the service is actually using: `{device_id, name, key, server}`. On a fresh
  /// install the id/name are derived from the phone (stable 4-digit suffix, persisted
  /// natively) and the key is the default. The UI MUST load this before saving — [saveConfig]
  /// writes back whatever is displayed, so an unloaded field would overwrite the real value.
  static Future<Map<String, String>> savedConfig() async {
    final m = await _m.invokeMethod<Map>('savedConfig');
    return m == null ? {} : Map<String, String>.from(m);
  }

  /// Whether the control-plane service is enabled (i.e. it should be running).
  static Future<bool> isServiceEnabled() async =>
      (await _m.invokeMethod<bool>('isServiceEnabled')) ?? false;

  static Future<bool> isDefaultDialer() async =>
      (await _m.invokeMethod<bool>('isDefaultDialer')) ?? false;

  /// App version for the title bar, e.g. "0.1.18(123)".
  static Future<String> appVersion() async =>
      (await _m.invokeMethod<String>('appVersion')) ?? '';

  /// Whether calls are routed to the wired headset (the USB sound-card bridge).
  static Future<bool> getWiredHeadset() async =>
      (await _m.invokeMethod<bool>('getWiredHeadset')) ?? true;

  /// Route calls to the wired headset (bridge) when true, else the earpiece.
  static Future<void> setWiredHeadset(bool wired) =>
      _m.invokeMethod('setWiredHeadset', {'wired': wired});

  /// Whether DialF keeps itself running (auto-restart on boot/power/network/swipe).
  static Future<bool> getKeepRunning() async =>
      (await _m.invokeMethod<bool>('getKeepRunning')) ?? true;

  /// Keep DialF running as long as possible when true; when false, never auto-(re)launch.
  static Future<void> setKeepRunning(bool keep) =>
      _m.invokeMethod('setKeepRunning', {'keep': keep});

  static Future<void> requestDialerRole() => _m.invokeMethod('requestDialerRole');

  static Future<void> openDefaultAppsSettings() =>
      _m.invokeMethod('openDefaultAppsSettings');

  /// Persist the service config (device id / name / shared key / optional host:port).
  static Future<void> saveConfig({
    required String deviceId,
    required String name,
    required String key,
    String server = '',
  }) =>
      _m.invokeMethod('saveConfig', {
        'device_id': deviceId,
        'name': name,
        'key': key,
        'server': server,
      });

  /// 扫码配对写入：原子替换 key/server 并记录配对电脑名。原生写入边界
  /// 再次校验通话状态；返回 "saved" | "invalid_key" | "blocked_call" |
  /// "commit_failed"——只有 "saved" 才允许向电脑上报保存回执。
  static Future<String> applyPairedConfig({
    required String key,
    required String server,
    required String computerName,
  }) async =>
      (await _m.invokeMethod<String>('applyPairedConfig', {
        'key': key,
        'server': server,
        'computer_name': computerName,
      })) ??
      'commit_failed';

  /// 当前通话状态：idle/active/unknown（统一契约）。unknown＝无独立可证实
  /// 证据（如全新安装无权限）；配对替换必须按未知阻止（保护当前通话）。
  static Future<String> currentCallState() async =>
      (await _m.invokeMethod<String>('currentCallState')) ?? 'unknown';

  static Future<Map<String, dynamic>?> currentUiCall() async {
    final value = await _m.invokeMethod<Map>('currentUiCall');
    return value == null ? null : Map<String, dynamic>.from(value);
  }

  static Future<String> hangupUiCall(String callId) async =>
      (await _m.invokeMethod<String>('hangupUiCall', {'call_id': callId})) ?? 'failed';

  /// 请求 READ_PHONE_STATE 运行时权限，以获取系统级通话证据；
  /// 返回是否已授权（拒绝时通话状态如实保持 unknown）。
  static Future<bool> requestPhoneStatePermission() async =>
      (await _m.invokeMethod<bool>('requestPhoneStatePermission')) ?? false;

  /// 配对写入后的可观察重连。返回 "reconnecting" | "deferred_call" |
  /// "not_running" | "already_connected" | "invalid_server"——UI 按真实值
  /// 转述，绝不假称已连接；重连结果以首页 status 事件为准。
  static Future<String> reconnectAfterPairing() async =>
      (await _m.invokeMethod<String>('reconnectAfterPairing')) ?? 'not_running';

  /// Start the headless control-plane service (auto-discovers dialfd, runs locked).
  static Future<void> startService() => _m.invokeMethod('startService');

  /// Stop the control-plane service.
  static Future<void> stopService() => _m.invokeMethod('stopService');
}
