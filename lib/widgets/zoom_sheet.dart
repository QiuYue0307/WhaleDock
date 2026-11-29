import 'package:flutter/material.dart';

import '../theme.dart';

/// 缩放选项条：从底部弹出，一行进度条 + 右侧当前百分比
///
/// 工作台与「选项 - 工作台设置」共用同一份样式，与常见浏览器一致：
/// 拖动时数字实时跟随，松手回调一次，由调用方保存并应用
Future<void> showZoomSheet(
  BuildContext context, {
  required double initial,
  required ValueChanged<double> onCommit,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: WhaleColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _ZoomSheet(initial: initial, onCommit: onCommit),
  );
}

class _ZoomSheet extends StatefulWidget {
  final double initial;
  final ValueChanged<double> onCommit;
  const _ZoomSheet({required this.initial, required this.onCommit});

  @override
  State<_ZoomSheet> createState() => _ZoomSheetState();
}

class _ZoomSheetState extends State<_ZoomSheet> {
  late double _v = widget.initial;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFE2E8F0),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('缩放',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const Spacer(),
                Text('${(_v * 100).round()}%',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: WhaleColors.blue)),
              ],
            ),
            Row(
              children: [
                Text('小',
                    style:
                        TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                Expanded(
                  child: Slider(
                    value: _v,
                    min: 0.5,
                    max: 1.5,
                    divisions: 20,
                    onChanged: (x) => setState(() => _v = x),
                    onChangeEnd: widget.onCommit,
                  ),
                ),
                Text('大',
                    style:
                        TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 方向选项条：与缩放同宽同款，一排三个（自动 / 竖屏 / 横屏）
Future<void> showOrientationSheet(
  BuildContext context, {
  required String initial,
  required ValueChanged<String> onPick,
}) {
  const items = [
    ('auto', '自动'),
    ('portrait', '竖屏'),
    ('landscape', '横屏'),
  ];
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: WhaleColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFE2E8F0),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 10),
            const Row(
              children: [
                Text('全屏方向',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (final it in items) ...[
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        onPick(it.$1);
                        Navigator.pop(ctx);
                      },
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        decoration: BoxDecoration(
                          color: initial == it.$1
                              ? WhaleColors.blue.withOpacity(0.14)
                              : const Color(0xFFF4F7FD),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: initial == it.$1
                                ? WhaleColors.blue.withOpacity(0.45)
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Text(it.$2,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: initial == it.$1
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: initial == it.$1
                                  ? WhaleColors.blue
                                  : WhaleColors.textGrey,
                            )),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    ),
  );
}
