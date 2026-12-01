import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../widgets/motion.dart';
import '../tokens/radius.dart';
import '../tokens/spacing.dart';

/// 枢纽页顶部的概览卡：整页最重要的一件事，一眼看完
///
/// 几何照 dsh-go 的 `OverviewCard`（`ref/dsh-go/app/lib/ui/common/overview_card.dart:40-229`）：
///
/// ```
/// ┌──────────────────────────────────────────────┐
/// │ ( 52 )  标题                              ›  │
/// │         副标题                               │
/// └──────────────────────────────────────────────┘
/// ```
///
/// - 图形位 52、距卡片左 / 上 / 下都是 16；
/// - 图形与文字之间 14；
/// - 箭头字形右缘距卡片右缘 16（Material 箭头字形本身偏左 3，补回来）；
/// - 整卡可点，按下缩到 0.97。
class OverviewCard extends StatelessWidget {
  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  static const avatarSize = 52.0;
  static const inset = AppSpacing.gutter;
  static const gap = 14.0;

  /// 箭头字形的视觉修正：20 的 Material 箭头，墨迹右缘在 15.58/24，差 3
  static const chevronNudge = 3.0;

  const OverviewCard({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.tile);
    return Semantics(
      button: onTap != null,
      child: Pressable(
        child: Material(
        color: WhaleColors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: WhaleColors.divider),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(inset, inset, 12, inset),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: avatarSize,
                  child: Center(child: leading),
                ),
                const SizedBox(width: gap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: WhaleColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onTap != null)
                  Transform.translate(
                    offset: const Offset(chevronNudge, 0),
                    child: Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: WhaleColors.textGrey,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// 概览卡的图形位：圆形浅色底 + 图标（36 的内圆在 52 的槽里居中）
class OverviewGlyph extends StatelessWidget {
  final IconData icon;
  final double size;
  const OverviewGlyph(this.icon, {super.key, this.size = OverviewCard.avatarSize});

  @override
  Widget build(BuildContext context) {
    final dark = WhaleTheme.isDark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: WhaleColors.blue.withOpacity(dark ? 0.20 : 0.10),
        shape: const CircleBorder(),
      ),
      child: SizedBox.square(
        dimension: size,
        child: Icon(icon, size: size * 0.44, color: WhaleColors.blue),
      ),
    );
  }
}
