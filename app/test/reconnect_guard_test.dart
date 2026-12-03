import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dialf_phone/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('dialf/telecom');
  const events = EventChannel('dialf/events');
  testWidgets('电话状态未知时重连不触发底层连接变更', (tester) async {
    var reconnects = 0;
    late MockStreamHandlerEventSink sink;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (_, eventSink) { sink = eventSink; }));
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'savedConfig': return {'server': '192.168.1.2:8765'};
        case 'isServiceEnabled': return true;
        case 'getWiredHeadset': return true;
        case 'isDefaultDialer': return true;
        case 'currentCallState': return 'unknown';
        case 'reconnectAfterPairing': reconnects++; return 'reconnecting';
        default: return null;
      }
    });
    await tester.pumpWidget(const DialfApp()); await tester.pump();
    sink.success({'type': 'status', 'connected': false, 'reason': 'key_rejected'}); await tester.pump();
    expect(find.text('电脑拒绝了连接密钥，请重新扫码配对'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('重新连接'), 200);
    await tester.tap(find.text('重新连接')); await tester.pump();
    expect(reconnects, 0);
    expect(find.textContaining('电话状态未知'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    messenger.setMockStreamHandler(events, null);
    messenger.setMockMethodCallHandler(methods, null);
  });
}
