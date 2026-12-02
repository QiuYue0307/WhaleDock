import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';

/// 一个动作项：图标 + 标题 + 可选说明，危险操作单独标红
class WdAction {
  final IconData icon;
  final String label;
  final String? description;
  final bool danger;
  final VoidCallback? onTap;

  const WdAction({
    required this.icon,
    required this.label,
    this.description,
    this.danger = false,
    required this.onTap,
  });
}

class WdActionGroup {
  final String? title;
  final List<WdAction> actions;

  const WdActionGroup({this.title, required this.actions});
}

/// 统一动作面板：分组、底部弹出、危险操作单独收尾
///
/// 设计依据（emil-design-eng）：动作面板是低频交互，200–300ms easeOut；
/// 每项必须有可读标题，危险操作不与普通操作混排；点击后先关面板再执行，
/// 避免用户看到面板还挂着执行结果。
Future<void> showWdActionSheet(
  BuildContext context, {
  String? title,
  required List<WdActionGroup> groups,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final normal = <WdAction>[];
      final danger = <WdAction>[];
      for (final g in groups) {
        for (final a in g.actions) {
          (a.danger ? danger : normal).add(a);
        }
      }
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: WD.gap10),
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WD.pagePadding,
                  WD.gap3,
                  WD.pagePadding,
                  WD.gap6,
                ),
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: WD.fontStrong,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
              ),
            for (final g in groups)
              if (g.actions.any((a) => !a.danger)) ...[
                if (g.title != null)
                  _GroupLabel(text: g.title!),
                for (final a in g.actions)
                  if (!a.danger) _ActionTile(action: a, ctx: ctx),
              ],
            if (danger.isNotEmpty) ...[
              const Divider(height: 1),
              for (final a in danger) _ActionTile(action: a, ctx: ctx),
            ],
          ],
        ),
      );
    },
  );
}

class _GroupLabel extends StatelessWidget {
  final String text;
  const _GroupLabel({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap10,
        WD.pagePadding,
        WD.gap3,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: WD.fontAux,
          fontWeight: FontWeight.w600,
          color: WhaleColors.textGrey,
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final WdAction action;
  final BuildContext ctx;
  const _ActionTile({required this.action, required this.ctx});

  @override
  Widget build(BuildContext context) {
    final color = action.danger ? WhaleColors.danger : WhaleColors.textPrimary;
    final disabled = action.onTap == null;
    return ListTile(
      enabled: !disabled,
      leading: Icon(action.icon, size: 20, color: action.danger
          ? WhaleColors.danger
          : WhaleColors.textGrey),
      title: Text(
        action.label,
        style: TextStyle(fontSize: WD.fontBody, color: color),
      ),
      subtitle: action.description == null
          ? null
          : Text(
              action.description!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
            ),
      onTap: disabled
          ? null
          : () {
              Navigator.of(ctx).pop();
              // 先让面板走完关闭，再执行动作；避免弹窗/页面切换时面板还在
              WidgetsBinding.instance.addPostFrameCallback((_) {
                action.onTap!();
              });
            },
    );
  }
}
