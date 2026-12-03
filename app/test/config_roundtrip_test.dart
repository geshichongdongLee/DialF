// The settings screen must load what is stored before it can save. It writes back whatever
// it displays, so a field it never filled in would overwrite the real value with a default —
// the same class of bug that once reset the shared key to `change-me` and unpaired the phone.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dialf_phone/settings_page.dart';

const _telecom = MethodChannel('dialf/telecom');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> stored;
  late List<Map<dynamic, dynamic>> saves;
  late bool defaultDialer;
  late List<String> roleActions;

  void mockNative() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_telecom, (call) async {
      switch (call.method) {
        case 'savedConfig':
          return stored;
        case 'saveConfig':
          saves.add(call.arguments as Map);
          return null;
        case 'isDefaultDialer':
          return defaultDialer;
        case 'openDefaultAppsSettings':
        case 'requestDialerRole':
          roleActions.add(call.method);
          return null;
        case 'isServiceEnabled':
          return false;
        case 'getWiredHeadset':
        case 'getKeepRunning':
          return true;
        default:
          return null;
      }
    });
  }

  setUp(() {
    saves = [];
    defaultDialer = false;
    roleActions = [];
    stored = {
      'device_id': 'pixel-9-pro-4827',
      'name': 'Pixel 9 Pro',
      'key': 'real-lan-key',
      'server': '192.168.1.50:8765',
      'paired_computer': '办公 MacBook',
    };
    mockNative();
  });

  Future<void> openSettings(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
        MaterialApp(home: SettingsPage(onChanged: () {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高级设置'));
    await tester.pumpAndSettle();
  }

  TextField keyField(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField).at(3)); // id/name/addr/key

  testWidgets('默认拨号已授予后仍可打开系统设置更换', (tester) async {
    defaultDialer = true;
    await openSettings(tester);
    await tester.tap(find.text('更换'));
    await tester.pump();
    expect(roleActions, ['openDefaultAppsSettings']);
    defaultDialer = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('未授予默认拨号角色'), findsOneWidget);
    await tester.tap(find.text('去设置'));
    await tester.pump();
    expect(roleActions.last, 'requestDialerRole');
  });

  testWidgets('配对电脑与遮蔽密钥输入；已保存地址可见', (tester) async {
    await openSettings(tester);

    expect(find.text('办公 MacBook'), findsOneWidget);
    // 密钥为可编辑输入框：载入已存值，默认打码显示（obscureText）
    expect(keyField(tester).controller!.text, 'real-lan-key');
    expect(keyField(tester).obscureText, isTrue);
    expect(find.text('192.168.1.50:8765'), findsWidgets);
  });

  testWidgets('密钥可见性切换：打码↔明文可往复', (tester) async {
    await openSettings(tester);

    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    expect(keyField(tester).obscureText, isFalse);

    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pumpAndSettle();
    expect(keyField(tester).obscureText, isTrue);
  });

  testWidgets('手动保存回写真实密钥而非默认值', (tester) async {
    await openSettings(tester);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saves, hasLength(1));
    expect(saves.single['key'], 'real-lan-key');
    expect(saves.single['server'], '192.168.1.50:8765');
  });

  testWidgets('清空地址即清除钉选（交还 mDNS 发现）', (tester) async {
    await openSettings(tester);
    await tester.enterText(
        find.widgetWithText(TextField, '192.168.1.50:8765'), '');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saves.single['server'], '');
    expect(saves.single['key'], 'real-lan-key');
  });
}
