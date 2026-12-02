import 'package:flutter/material.dart';

import '../design/tokens/radius.dart';
import '../runner.dart';
import '../theme.dart';
import '../widgets/peak_price_line.dart';
import '../widgets/wave_card.dart';

class AccountSection extends StatelessWidget {
  final double riceFill;
  final String apiKey;
  final Balance? balance;
  final bool loading;
  final bool queried;
  final bool failed;
  final String? bubbleText;
  final VoidCallback onTapCharacter;

  /// 彩蛋生效时：余额显示为零
  final bool zeroed;

  /// 窄抽屉：收窄右侧饭团占位，避免整卡缩放
  final bool compact;

  /// 余额滚动：第一帧显示上次缓存值，查到新值后从旧值滚到新值
  final double? rollFrom;
  final double? rollTo;

  /// 米饭碗定位（粒子从碗口飞出）
  final GlobalKey riceKey;
  final void Function(double ax, double ay) onPoke;
  final VoidCallback onOpenAccounting;
  final VoidCallback onEditKey;
  final VoidCallback onEggQuery;

  /// 查询成功且数值未变：数字短暂变蓝，作为「查过了」的反馈
  final bool flashOk;
  final VoidCallback onOpenPlatform;
  final VoidCallback onTopUp;

  const AccountSection({
    required this.riceFill,
    required this.apiKey,
    required this.balance,
    required this.loading,
    required this.queried,
    required this.failed,
    required this.rollFrom,
    required this.rollTo,
    required this.zeroed,
    this.compact = false,
    required this.riceKey,
    required this.onPoke,
    required this.bubbleText,
    required this.onTapCharacter,
    required this.onOpenAccounting,
    required this.onEditKey,
    required this.onEggQuery,
    required this.flashOk,
    required this.onOpenPlatform,
    required this.onTopUp,
  });

  @override
  Widget build(BuildContext context) {
    if (apiKey.isEmpty) {
      // 没填 Key 时也是一张「账户卡片」，与填完后同样大小
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 200),
            padding: const EdgeInsets.fromLTRB(16, 14, 14, 16),
            decoration: BoxDecoration(
              color: WhaleColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.tile),
              border: Border.all(color: WhaleColors.blue.withOpacity(0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.waves, color: WhaleColors.blue, size: 22),
                    const SizedBox(width: 8),
                    const Text(
                      'DSH 账户',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: onEditKey,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(0, 30),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        '填写 Key',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '尚未配置 DeepSeek API Key',
                  style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
                ),
                const SizedBox(height: 4),
                Text(
                  '配置后这里会显示余额，并可用于对话',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                ),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    '填入后可查询余额并用于对话',
                    style: TextStyle(
                      fontSize: 10,
                      color: WhaleColors.textGrey.withOpacity(0.7),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    if (compact) {
      return _compactCard(balance);
    }

    // 配置完成后：左上为余额图标、右下为鲸鱼形象；
    // 时段提示与三个操作统一落在左下角，右侧整列留给鲸鱼与气泡
    final currency = balance?.currency ?? 'CNY';
    final failedNow = failed && !loading && rollTo == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            '账户与余额',
            style: TextStyle(
              fontSize: 12,
              color: WhaleColors.textGrey,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        TweenAnimationBuilder<double>(
          key: ValueKey(apiKey),
          tween: Tween<double>(begin: 0, end: 1),
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, 12 * (1 - t)),
              child: child,
            ),
          ),
          // 固定最小高度：右上角按钮与右下角鲸鱼需要各自的落点，避免重叠。
          // IntrinsicHeight 让 Column 拿到确定高度，下方 Spacer 才能把时段与
          // 操作压到卡片底部
          child: ConstrainedBox(
            // 气泡移到鲸鱼左上方后，纵向不再需要为它留整段空白，高度收回一些
            constraints: const BoxConstraints(minHeight: 200),
            child: IntrinsicHeight(
              child: WaveCard(
                showCharacter: false,
                riceFill: zeroed ? 0 : riceFill,
                onTapCharacter: onTapCharacter,
                onShake: onPoke,
                bubbleText: bubbleText,
                riceKey: riceKey,
                rightInset: compact ? 84 : 104,
                riceSize: compact ? 72 : 92,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 左上角只放数字；米饭在右侧 WaveCard 里生长
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '余额',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: WhaleColors.textGrey,
                                ),
                              ),
                              const SizedBox(height: 2),
                              _BalanceValue(
                                from: rollFrom,
                                to: rollTo,
                                currency: currency,
                                loading: loading,
                                failed: failedNow,
                                flashOk: flashOk,
                              ),
                              if (failed && !loading)
                                Padding(
                                  padding: EdgeInsets.only(top: 3),
                                  child: Text(
                                    '余额未自动同步',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: WhaleColors.textGrey,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        // 查询按钮常驻：真正的按钮（实底 + 圆角 + 内边距），
                        // 1 秒冷却在逻辑里，按钮不置灰——置灰会让人以为卡住
                        Padding(
                          padding: const EdgeInsets.only(left: 10),
                          child: SizedBox(
                            height: 30,
                            child: FilledButton.icon(
                              onPressed: onEggQuery,
                              icon: const Icon(Icons.search, size: 15),
                              label: const Text(
                                '查询',
                                style: TextStyle(fontSize: 13),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: WhaleColors.blue.withOpacity(
                                  0.90,
                                ),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(15),
                                ),
                                elevation: 0,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    // 右边界按鲸鱼占位收窄，文字不会压到鲸鱼身上；
                    // 整块下移 6px（不改内边距，避免动到卡片布局）
                    Transform.translate(
                      offset: const Offset(0, 6),
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: compact ? 78 : WaveCard.whaleSize - 4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (balance != null && !balance!.available)
                              Padding(
                                padding: EdgeInsets.only(bottom: 2),
                                child: Text(
                                  '余额不足，充值后可继续使用',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: WhaleColors.danger,
                                  ),
                                ),
                              ),
                            const PeakPriceLine(),
                            const SizedBox(height: 2),
                            // 三个操作同一行、同样式：字号 12、无边框、间距 12
                            Wrap(
                              spacing: 12,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _CardAction('小鲸鱼账本', onOpenAccounting),
                                _CardAction('给鲸鲸买饭', onTopUp),
                                _CardAction('更改 API Key', onEditKey),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
  Widget _compactCard(Balance? balance) {
    final currency = balance?.currency ?? 'CNY';
    final failedNow = failed && !loading && rollTo == null;
    return TweenAnimationBuilder<double>(
      key: ValueKey(apiKey),
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: child),
      ),
      child: SizedBox(
        height: 176,
        child: WaveCard(
          showCharacter: false,
          riceFill: zeroed ? 0 : riceFill,
          onTapCharacter: onTapCharacter,
          onShake: onPoke,
          bubbleText: bubbleText,
          riceKey: riceKey,
          rightInset: 78,
          riceSize: 64,
          bottomInset: 8,
          radius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '余额',
                          style: TextStyle(
                            fontSize: 11,
                            color: WhaleColors.textGrey,
                          ),
                        ),
                        const SizedBox(height: 1),
                        _BalanceValue(
                          from: zeroed ? 0 : rollFrom,
                          to: zeroed ? 0 : rollTo,
                          currency: currency,
                          loading: loading,
                          failed: failedNow,
                          flashOk: flashOk,
                          compact: true,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    height: 30,
                    child: FilledButton.icon(
                      onPressed: onEggQuery,
                      icon: const Icon(Icons.refresh, size: 15),
                      label: const Text('刷新', style: TextStyle(fontSize: 12)),
                      style: FilledButton.styleFrom(
                        backgroundColor: WhaleColors.blue.withOpacity(0.90),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                        elevation: 0,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              PeakPriceLine(),
              const SizedBox(height: 2),
              Row(
                children: [
                  Expanded(child: _CompactAction('小鲸鱼账本', onOpenAccounting)),
                  Expanded(child: _CompactAction('给鲸鲸买饭', onTopUp)),
                  Expanded(child: _CompactAction('更改 API Key', onEditKey)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 余额卡片左下角的文字操作
///
/// 三处样式必须完全一致：此前记账单独写了样式，另两处用默认字号，
/// 同一行里粗细与字号都对不上
class _CardAction extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _CardAction(this.label, this.onTap);

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 26),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}

/// 窄卡片上的紧凑文字操作
class _CompactAction extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _CompactAction(this.label, this.onTap);

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 24),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            label,
            maxLines: 1,
            style: const TextStyle(fontSize: 10.5),
          ),
        ),
      ),
    );
  }

}


/// 余额数值：第一帧显示上次缓存值，查到新值后从旧值滚动到新值；
/// 同时右上角冒出变化数字（花掉红 -x / 充值绿 +x），随滚动淡出右上飘走

class _BalanceValue extends StatelessWidget {
  final double? from;
  final double? to;
  final String currency;
  final bool loading;
  final bool failed;
  final bool flashOk;
  final bool compact;

  const _BalanceValue({
    required this.from,
    required this.to,
    required this.currency,
    required this.loading,
    required this.failed,
    this.flashOk = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    // 三种状态统一字号，避免状态切换时卡片高度跳动
    // 常态就是深色：显式写死，不能靠继承（继承到的是海洋底那套白色）
    final big = TextStyle(
      fontSize: compact ? 23 : 28,
      fontWeight: FontWeight.w700,
      color: WhaleColors.textPrimary,
    );
    if (loading && to == null) {
      return Text(
        '查询中…',
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: WhaleColors.textGrey,
        ),
      );
    }
    if (failed && to == null) {
      return Text(
        '读取失败',
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: WhaleColors.danger,
        ),
      );
    }
    final a = (from ?? to ?? 0).toDouble();
    final b = (to ?? a).toDouble();
    final delta = b - a;
    final showDelta = delta.abs() > 0.004;
    final key = ValueKey('$a-$b');
    return Stack(
      clipBehavior: Clip.none,
      children: [
        TweenAnimationBuilder<double>(
          key: key,
          tween: Tween<double>(begin: a, end: b),
          // 数值没变就没有滚动可言，时长直接给 0，避免空转 1.4 秒
          duration: Duration(milliseconds: showDelta ? 1400 : 0),
          curve: Curves.easeInOutCubic,
          builder: (context, val, _) => AnimatedScale(
            // 数值未变时用「放大 + 变蓝」告诉用户查过了
            scale: flashOk ? 1.10 : 1.0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            child: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 260),
              style: big.copyWith(color: flashOk ? WhaleColors.blue : null),
              child: Text(
                compact
                    ? '${val.toStringAsFixed(2)} $currency'
                    : '${val.toStringAsFixed(2)} $currency',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        if (showDelta)
          Positioned(
            top: -6,
            right: -30,
            child: TweenAnimationBuilder<double>(
              key: ValueKey('d-$a-$b'),
              tween: Tween<double>(begin: 0, end: 1),
              duration: const Duration(milliseconds: 2000),
              curve: Curves.easeOut,
              builder: (context, t, _) {
                // 0~0.45 保持清晰，之后淡出并向右上飘、放大
                final fade = t < 0.45 ? 1.0 : (1 - (t - 0.45) / 0.55);
                return Opacity(
                  opacity: fade.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(16 * t, -16 * t),
                    child: Transform.scale(
                      scale: 1 + 0.25 * t,
                      alignment: Alignment.bottomLeft,
                      child: Text(
                        '${delta > 0 ? '+' : '−'}${delta.abs().toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: delta > 0
                              ? WhaleColors.ok
                              : WhaleColors.danger,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

