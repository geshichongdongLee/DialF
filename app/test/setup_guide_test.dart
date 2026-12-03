import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dialf_phone/setup_guide.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dialf/telecom');
  testWidgets('引导不把设备识别或保存地址当成连接成功，也不自动启动服务', (tester) async {
    var starts = 0;
    var completed = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'savedConfig': return {'server': '192.168.1.2:8765'};
        case 'isDefaultDialer': return true;
        case 'isServiceEnabled': return false;
        case 'getConnectedAudioDevice': return true;
        case 'startService': starts++; return null;
        case 'markSetupGuideSeen': completed = true; return null;
        default: return null;
      }
    });
    await tester.pumpWidget(const MaterialApp(home: SetupGuide()));
    await tester.pumpAndSettle();
    expect(find.textContaining('连接状态请在首页查看'), findsOneWidget);
    await tester.tap(find.text('下一步')); await tester.pumpAndSettle();
    expect(find.text('已设为默认电话应用。'), findsOneWidget);
    await tester.tap(find.text('下一步')); await tester.pumpAndSettle();
    expect(find.textContaining('实际通话音频仍需测试'), findsOneWidget);
    await tester.tap(find.text('下一步')); await tester.pumpAndSettle();
    expect(starts, 0);
    await tester.tap(find.text('启动服务')); await tester.pumpAndSettle();
    expect(starts, 1);
    await tester.tap(find.text('完成')); await tester.pumpAndSettle();
    expect(completed, isTrue);
  });
}
