import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dialf_phone/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('dialf/telecom');
  const events = EventChannel('dialf/events');
  testWidgets('手机事件驱动呼叫、接通、恢复与结束', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late MockStreamHandlerEventSink sink;
    Map<String, dynamic>? snapshot;
    messenger.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (_, eventSink) { sink = eventSink; }));
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'savedConfig': return {'device_id': 'test', 'name': 'test', 'key': 'test', 'server': ''};
        case 'isServiceEnabled': return true;
        case 'getWiredHeadset': return true;
        case 'currentCallState': return 'idle';
        case 'currentUiCall': return snapshot;
        default: return null;
      }
    });
    await tester.pumpWidget(const DialfApp());
    await tester.pump();
    sink.success({'type': 'ui_call', 'call_id': 'fake', 'phase': 'dialing', 'direction': 'out', 'number': '13800000000'});
    await tester.pump();
    expect(find.text('正在呼叫'), findsOneWidget);
    expect(find.text('等待对方接听'), findsOneWidget);
    sink.success({'type': 'ui_call', 'call_id': 'fake', 'phase': 'active', 'direction': 'out', 'number': '13800000000', 'elapsed_ms': 1000});
    await tester.pump();
    expect(find.text('通话中'), findsOneWidget);
    expect(find.text('00:01'), findsOneWidget);
    snapshot = {'type': 'ui_call', 'call_id': 'fake', 'phase': 'active', 'direction': 'out', 'number': '13800000000', 'elapsed_ms': 65000};
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('01:05'), findsOneWidget);
    sink.success({'type': 'ui_call', 'call_id': 'fake', 'phase': 'ended'});
    await tester.pump();
    expect(find.text('通话已结束'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('通话已结束'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    messenger.setMockStreamHandler(events, null);
    messenger.setMockMethodCallHandler(methods, null);
  });

  testWidgets('未跟踪的电话结束后重新查询并清除确认中状态', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String state = 'active';
    messenger.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (arguments, eventSink) {}));
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'savedConfig': return {'device_id': 'test', 'name': 'test', 'key': 'test', 'server': ''};
        case 'isServiceEnabled': return true;
        case 'getWiredHeadset': return true;
        case 'currentCallState': return state;
        case 'currentUiCall': return null;
        default: return null;
      }
    });
    await tester.pumpWidget(const DialfApp());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('通话状态确认中'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('通话状态确认中'), findsOneWidget);
    state = 'idle';
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('通话状态确认中'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    messenger.setMockStreamHandler(events, null);
    messenger.setMockMethodCallHandler(methods, null);
  });
}
