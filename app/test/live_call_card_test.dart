import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dialf_phone/live_call_card.dart';

void main() {
  testWidgets('呼叫、接通和结束分别显示，不把等待时间算成通话', (tester) async {
    Widget view(Map<String, dynamic> event) => MaterialApp(
      home: Scaffold(body: LiveCallCard(call: event)),
    );
    await tester.pumpWidget(view({'phase': 'dialing', 'direction': 'out', 'number': '13800000000'}));
    await tester.pump();
    expect(find.text('正在呼叫'), findsOneWidget);
    expect(find.text('等待对方接听'), findsOneWidget);
    expect(find.text('13800000000'), findsOneWidget);
    expect(find.text('00:00'), findsNothing);
    await tester.pumpWidget(view({'phase': 'active', 'direction': 'out', 'number': '13800000000', 'elapsed_ms': 125000}));
    await tester.pump();
    expect(find.text('通话中'), findsOneWidget);
    expect(find.text('02:05'), findsOneWidget);
    expect(find.text('等待对方接听'), findsNothing);
    await tester.pumpWidget(view({'phase': 'ended'}));
    await tester.pump();
    expect(find.text('通话已结束'), findsOneWidget);
    expect(find.text('02:05'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('无法证明接通时长时不伪造计时或号码', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: LiveCallCard(call: {'phase': 'active'})),
    ));
    await tester.pump();
    expect(find.text('计时暂不可用'), findsOneWidget);
    expect(find.text('号码不可用'), findsOneWidget);
    expect(find.text('00:00'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
