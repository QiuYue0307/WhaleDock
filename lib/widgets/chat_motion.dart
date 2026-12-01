import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';

/// 对话轻组件：流式吐字、气泡淡入、思考过程折叠
///
/// 从 chat_page 拆出，页面只保留布局与状态；后续继续拆消息列表与 composer。

class PacedText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const PacedText({required this.text, required this.style});

  @override
  State<PacedText> createState() => PacedTextState();
}

class PacedTextState extends State<PacedText> {
  String _shown = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant PacedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 55), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final target = widget.text.length;
      if (_shown.length >= target) {
        t.cancel();
        return;
      }
      final remaining = target - _shown.length;
      // 落后越多追得越快，但每帧至少 1 字（约 18 字/秒保底）
      final step = (remaining / 6).ceil().clamp(1, 14);
      final next = _shown.length + step;
      setState(() {
        _shown = widget.text.substring(0, next > target ? target : next);
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final waiting = widget.text.isEmpty;
    return Text(waiting ? '…' : _shown, style: widget.style);
  }
}

/// 新气泡淡入 + 上移 8，动效令牌里的标准时长
class ChatFadeIn extends StatelessWidget {
  final Widget child;

  const ChatFadeIn({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final reduced =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: reduced ? Duration.zero : WD.stdMs,
      curve: WD.switchCurve,
      builder: (context, v, c) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, 8 * (1 - v)), child: c),
      ),
      child: child,
    );
  }
}

/// 思考过程：默认收起成一行，点开看全文
class ReasoningBox extends StatefulWidget {
  final String text;

  const ReasoningBox({required this.text});

  @override
  State<ReasoningBox> createState() => ReasoningBoxState();
}

class ReasoningBoxState extends State<ReasoningBox> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.psychology_outlined,
                size: 14,
                color: WhaleColors.textGrey,
              ),
              const SizedBox(width: 4),
              Text(
                '思考过程',
                style: TextStyle(
                  fontSize: WD.fontAux,
                  color: WhaleColors.textGrey,
                ),
              ),
              Icon(
                _open ? Icons.expand_less : Icons.expand_more,
                size: 16,
                color: WhaleColors.textGrey,
              ),
            ],
          ),
        ),
        AnimatedSize(
          duration: (MediaQuery.maybeOf(context)?.disableAnimations ?? false)
              ? Duration.zero
              : WD.foldMs,
          curve: WD.switchCurve,
          alignment: Alignment.topLeft,
          child: _open
              ? Padding(
                  padding: const EdgeInsets.only(top: WD.gap3),
                  child: Text(
                    widget.text,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.6,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
