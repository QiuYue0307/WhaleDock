import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../widgets/motion.dart';
import '../tokens/radius.dart';
import '../tokens/spacing.dart';
import '../tokens/typography.dart';

/// 磁贴网格：两列等宽，同一行等高，行距与列距相同
///
/// 照 dsh-go 的 `TileGrid` 实现（`ref/dsh-go/app/lib/ui/common/tile_grid.dart:8-46`）：
/// 每行用 `IntrinsicHeight` + `Row(stretch)`，列用 `Expanded`，所以
///
/// - 两列宽度永远相等（不按内容比例分配）；
/// - 同一行里的卡等高（取较高的那块）；
/// - 最后一行不满时空位留白，绝不把单张卡拉成整行宽。
///
/// 几何常量取 `FeatureCard` 的真实值：内边距 14、图形槽 36、最小高度 112。
class TileGrid extends StatelessWidget {
  final List<Widget> children;
  final int columns;
  final double spacing;

  /// 首屏错峰淡入：卡片多时不至于整屏同时闪出来
  final bool animate;

  const TileGrid({
    super.key,
    required this.children,
    this.columns = 2,
    this.spacing = AppSpacing.tileGap,
    this.animate = true,
  }) : assert(columns > 0);

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final rows = <Widget>[];
    for (var start = 0; start < children.length; start += columns) {
      final cells = <Widget>[];
      for (var c = 0; c < columns; c++) {
        if (c > 0) cells.add(SizedBox(width: spacing));
        final i = start + c;
        Widget cell = i < children.length
            ? children[i]
            : const SizedBox.shrink();
        if (animate && i < children.length) {
          cell = AppearOnce(index: i, child: cell);
        }
        cells.add(Expanded(child: cell));
      }
      if (rows.isNotEmpty) rows.add(SizedBox(height: spacing));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: cells,
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }
}

/// 功能卡：图形在上、标题与说明在下，四边等内边距
///
/// 几何照 dsh-go `FeatureCard`（`ref/dsh-go/app/lib/ui/common/tile_grid.dart:64-204`）：
///
/// ```
/// ╭──────────────────────╮
/// │ (◎)                  │  36 图形
/// │                      │
/// │ 自动化任务            │  标题 15 / 600 / 1.35
/// │ 定时提醒和周期任务      │  说明 12 / 1.45，最多两行
/// ╰──────────────────────╯
/// ```
///
/// 内容用 `spaceBetween` 压到两端：说明只有一行时卡片不会缩矮，
/// 两行时标题也不会被顶到图形下面——同一行里所有卡的文字基线一致。
class FeatureCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool compact;

  static const padding = AppSpacing.tilePadding;
  static const glyph = AppSpacing.tileGlyph;
  static const glyphIcon = AppSpacing.tileGlyphIcon;
  static const minHeight = AppSpacing.tileMinHeight;

  const FeatureCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final dark = WhaleTheme.isDark;
    if (compact) {
      return Semantics(
        button: true,
        child: Pressable(
          child: Material(
            color: WhaleColors.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.tile),
              side: BorderSide(color: WhaleColors.divider),
            ),
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(padding, 10, 12, 10),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        color: WhaleColors.blue.withOpacity(dark ? 0.20 : 0.10),
                        shape: const CircleBorder(),
                      ),
                      child: SizedBox.square(
                        dimension: glyph,
                        child: Icon(icon, size: glyphIcon, color: WhaleColors.blue),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: AppType.strong, fontWeight: FontWeight.w600, color: WhaleColors.textPrimary)),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, height: 1.35, color: WhaleColors.textGrey)),
                          ],
                        ],
                      ),
                    ),
                    if (onTap != null)
                      Icon(Icons.chevron_right, size: 20, color: WhaleColors.textGrey),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    final radius = BorderRadius.circular(AppRadius.tile);
    return Semantics(
      button: true,
      // Pressable 只负责按压缩放，点击交给里面的 InkWell（同 dsh-go 的写法）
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
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: minHeight),
              child: Padding(
                padding: const EdgeInsets.all(padding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        DecoratedBox(
                          decoration: ShapeDecoration(
                            color: WhaleColors.blue.withOpacity(
                              dark ? 0.20 : 0.10,
                            ),
                            shape: const CircleBorder(),
                          ),
                          child: SizedBox.square(
                            dimension: glyph,
                            child: Icon(
                              icon,
                              size: glyphIcon,
                              color: WhaleColors.blue,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.tileGap),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppType.strong,
                              height: 1.35,
                              fontWeight: FontWeight.w600,
                              color: WhaleColors.textPrimary,
                            ),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              subtitle!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.45,
                                color: WhaleColors.textGrey,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 分组标题：16 的页面留白之外再缩进 8，和卡片的正文左缘对齐
///
/// 照 dsh-go `SettingsSection`（`ref/dsh-go/app/lib/ui/settings/settings_widgets.dart:363-367`）。
class SectionTitle extends StatelessWidget {
  final String text;
  const SectionTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: WhaleColors.textGrey,
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
  }
}
