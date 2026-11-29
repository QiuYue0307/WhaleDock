import 'package:flutter/material.dart';

/// 九宫格图标：取意自 Minecraft 工作台，纯代码绘制，任意尺寸下保持清晰
class NineGridIcon extends StatelessWidget {
  final double size;
  final Color color;
  final bool filled;

  /// 顶部三格中被点亮的那一格（0=左上 1=上中 2=右上），null 为都不亮。
  /// 由外层驱动，保证「同时只有一格亮」
  final int? highlight;

  const NineGridIcon({
    super.key,
    this.size = 24,
    this.color = const Color(0xFF4D6BFE),
    this.filled = true,
    this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _NineGridPainter(
            color: color, filled: filled, highlight: highlight),
      ),
    );
  }
}

class _NineGridPainter extends CustomPainter {
  final Color color;
  final bool filled;
  final int? highlight;

  _NineGridPainter({
    required this.color,
    required this.filled,
    this.highlight,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final rad = s * 0.22;

    if (filled) {
      final bg = Paint()..color = color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, s, s), Radius.circular(rad)),
        bg,
      );
    } else {
      final border = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.07;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, s, s), Radius.circular(rad)),
        border,
      );
    }

    // 3x3 的格子，留出边距
    final pad = s * 0.2;
    final inner = s - pad * 2;
    final gap = inner * 0.12;
    final cell = (inner - gap * 2) / 3;
    // 非高亮格压暗：实心底上一律纯白的话，高亮格也看不出来
    final cellPaint = Paint()
      ..color = (filled ? Colors.white : color)
          .withOpacity(highlight == null ? 1.0 : 0.55);

    // 强调色：实心底上用底色（白）显形，描边版用主色加深
    final hot = Paint()
      ..color = filled ? Colors.white : color.withOpacity(1);

    for (var r = 0; r < 3; r++) {
      for (var c = 0; c < 3; c++) {
        final left = pad + c * (cell + gap);
        final top = pad + r * (cell + gap);
        final rect = Rect.fromLTWH(left, top, cell, cell);
        final lit = r == 0 && highlight != null && highlight == c;
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(cell * 0.25)),
          lit ? hot : cellPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _NineGridPainter old) =>
      old.color != color || old.filled != filled || old.highlight != highlight;
}
