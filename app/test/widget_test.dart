// Smoke test: the app builds and shows the redesigned home.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dialf_phone/main.dart';

const _telecom = MethodChannel('dialf/telecom');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_telecom, (call) async {
      switch (call.method) {
        case 'savedConfig':
          return {'device_id': 'k50-5557', 'name': 'K50', 'key': 'k', 'server': ''};
        case 'isServiceEnabled':
          return false;
        case 'getWiredHeadset':
        case 'getKeepRunning':
          return true;
        case 'isDefaultDialer':
          return false;
        case 'currentCallState':
          return 'unknown';
        default:
          return null;
      }
    });
  });

  testWidgets('DialfApp renders home hierarchy', (WidgetTester tester) async {
    await tester.pumpWidget(const DialfApp());
    await tester.pumpAndSettle();

    expect(find.text('面试电话助手'), findsWidgets);
    expect(find.text('服务未启动'), findsOneWidget);
    expect(find.text('手机服务'), findsOneWidget);
    expect(find.text('未启用'), findsOneWidget);
    expect(find.text('音频设备'), findsOneWidget);
    expect(find.text('暂无法识别'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('连接设置'), 250);
    expect(find.text('连接设置'), findsOneWidget);
    expect(find.text('启动服务'), findsOneWidget);
  });
}
