import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dialf_phone/live_call_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dialf/telecom');
  testWidgets('挂断只提交当前通话身份并等待系统终态', (tester) async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'hangupUiCall') {
        calls.add((call.arguments as Map)['call_id'] as String);
        return 'requested';
      }
      return null;
    });
    Widget page(Map<String, dynamic> data) => MaterialApp(home: Scaffold(body: LiveCallCard(call: data)));
    await tester.pumpWidget(page({'phase':'active', 'call_id':'test-1', 'elapsed_ms':1000}));
    await tester.tap(find.text('挂断电话')); await tester.pump();
    expect(calls, ['test-1']);
    expect(find.text('正在挂断…'), findsOneWidget);
    expect(find.text('通话中'), findsOneWidget);
    await tester.pumpWidget(page({'phase':'active', 'call_id':'test-1', 'elapsed_ms':2000}));
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('挂断电话'), findsOneWidget);
    expect(find.textContaining('尚未收到结束状态'), findsOneWidget);
    await tester.pumpWidget(page({'phase':'unknown'})); await tester.pump();
    expect(find.text('挂断电话'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });
}
