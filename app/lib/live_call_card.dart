import 'dart:async';

import 'package:flutter/material.dart';
import 'telecom.dart';

/// 本地 UI 展示；号码与计时仅存在于当前界面，不写日志或持久化。
class LiveCallCard extends StatefulWidget {
  const LiveCallCard({super.key, required this.call});
  final Map<String, dynamic> call;

  @override
  State<LiveCallCard> createState() => _LiveCallCardState();
}

class _LiveCallCardState extends State<LiveCallCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  Timer? _timer;
  Stopwatch? _clock;
  int? _baseMillis;
  bool _hangupPending = false;
  Timer? _hangupTimer;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
    _resetClock();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateAnimation();
  }

  @override
  void didUpdateWidget(covariant LiveCallCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.call != widget.call) {
      if (oldWidget.call['call_id'] != widget.call['call_id']) {
        _hangupTimer?.cancel();
        _hangupPending = false;
      }
      if (widget.call['phase'] == 'ended') _hangupTimer?.cancel();
      _resetClock();
      _updateAnimation();
    }
  }

  void _resetClock() {
    _timer?.cancel();
    _clock?.stop();
    _baseMillis = widget.call['elapsed_ms'] is int ? widget.call['elapsed_ms'] as int : null;
    _clock = null;
    if (widget.call['phase'] == 'active' && _baseMillis != null) {
      _clock = Stopwatch()..start();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _hangup(String callId) async {
    setState(() => _hangupPending = true);
    String result;
    try { result = await Native.hangupUiCall(callId); } catch (_) { result = 'failed'; }
    if (!mounted || widget.call['call_id'] != callId) return;
    if (!['dialing', 'ringing', 'active', 'holding'].contains(widget.call['phase'])) {
      setState(() => _hangupPending = false);
      return;
    }
    if (result != 'requested') {
      setState(() => _hangupPending = false);
      final message = result == 'stale' ? '通话状态已变化，请查看手机当前状态' : '挂断请求失败，请重试';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    _hangupTimer?.cancel();
    _hangupTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted || widget.call['call_id'] != callId) return;
      setState(() => _hangupPending = false);
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(content: Text('尚未收到结束状态，请检查手机通话')));
    });
  }

  void _updateAnimation() {
    if (['dialing', 'ringing', 'active'].contains(widget.call['phase']) &&
        !MediaQuery.disableAnimationsOf(context)) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _hangupTimer?.cancel();
    _clock?.stop();
    _pulse.dispose();
    super.dispose();
  }

  String _duration(int milliseconds) {
    final seconds = milliseconds ~/ 1000;
    final hours = seconds ~/ 3600;
    final minutes = (seconds ~/ 60) % 60;
    final remainder = seconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:${two(minutes)}:${two(remainder)}' : '${two(minutes)}:${two(remainder)}';
  }

  @override
  Widget build(BuildContext context) {
    final phase = widget.call['phase'] as String? ?? 'unknown';
    final direction = widget.call['direction'] as String? ?? 'unknown';
    final outgoing = direction == 'out';
    final title = switch (phase) {
      'dialing' => outgoing ? '正在呼叫' : '电话连接中',
      'ringing' => outgoing ? '正在呼叫' : '来电响铃',
      'active' => '通话中',
      'holding' => '通话保持中',
      'ending' => '正在结束通话',
      'ended' => '通话已结束',
      _ => '通话状态确认中',
    };
    final number = widget.call['number'] as String?;
    final callId = widget.call['call_id'] as String?;
    final canHangup = callId != null && callId.isNotEmpty &&
        ['dialing', 'ringing', 'active', 'holding'].contains(phase);
    final subtitle = (phase == 'dialing' || phase == 'ringing') && outgoing
        ? '等待对方接听'
        : phase == 'unknown' ? '请查看手机电话状态' : '';
    final elapsed = _baseMillis == null ? null : _baseMillis! + (_clock?.elapsedMilliseconds ?? 0);
    return Card(
      color: const Color(0xffedf4ff),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(children: [
          AnimatedBuilder(
            animation: _pulse,
            builder: (context, _) {
              final scale = 1.0 + (_pulse.isAnimating ? _pulse.value * .22 : 0.0);
              return SizedBox(
                height: 126, width: 126,
                child: Stack(alignment: Alignment.center, children: [
                  Transform.scale(scale: scale, child: Container(
                    width: 96, height: 96,
                    decoration: BoxDecoration(shape: BoxShape.circle,
                      color: Colors.blue.withValues(alpha: _pulse.isAnimating ? .13 * (1 - _pulse.value) : .08)),
                  )),
                  Container(width: 76, height: 76, decoration: const BoxDecoration(
                    shape: BoxShape.circle, color: Color(0xffdceaff)),
                    child: const Icon(Icons.phone_in_talk, color: Color(0xff2165c5), size: 38)),
                ]),
              );
            },
          ),
          const SizedBox(height: 14),
          Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xff172b4d))),
          const SizedBox(height: 8),
          Text(number == null || number.isEmpty ? '号码不可用' : number,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, color: Color(0xff314c72))),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 6), Text(subtitle, style: const TextStyle(color: Color(0xff62738a))),
          ],
          if (phase == 'active') ...[
            const SizedBox(height: 12),
            Text(elapsed == null ? '计时暂不可用' : _duration(elapsed),
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: Color(0xff2165c5))),
          ],
          if (canHangup) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xffc63838),
                  foregroundColor: Colors.white),
              onPressed: _hangupPending ? null : () => _hangup(callId),
              icon: const Icon(Icons.call_end),
              label: Text(_hangupPending ? '正在挂断…' : '挂断电话'),
            ),
          ],
        ]),
      ),
    );
  }
}
