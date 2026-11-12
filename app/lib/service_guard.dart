import 'package:flutter/material.dart';

/// 停止手机服务的统一确认对话框（首页与设置页共用，R5 保护语义一致）：
/// 按当前通话状态如实描述影响；通话中/状态未知时明确说明保护限制。
/// 返回 true 表示用户确认停止。
Future<bool> confirmStopService(BuildContext context, String callState) async {
  final impact = switch (callState) {
    'active' =>
      '当前有通话进行中：停止服务将失去对通话的控制（通话不会被挂断，'
          '但无法再接收控制指令）。确定停止？',
    'unknown' =>
      '暂时无法确认通话状态：若当前有通话，停止服务将失去对通话的控制'
          '（通话不会被挂断）。确定停止？',
    _ =>
      '停止后手机将不再连接电脑，面试机器人无法通过本机拨打/控制电话。确定停止？',
  };
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('停止手机服务'),
          content: Text(impact),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('停止')),
          ],
        ),
      ) ??
      false;
}
