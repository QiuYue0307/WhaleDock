import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../util/holidays.dart';
import '../util/peak_pricing.dart';

/// 计价时段提示：显示当前为高峰或空闲时段、距切换的剩余时间
///
/// 行尾的圆圈点开是说明弹窗（无按钮、点空白处关闭）：大字显示软件算出的
/// 北京时间并实时走动，下面是官方规则原文与当前时间来源，出问题时一眼能核对。
class PeakPriceLine extends StatefulWidget {
  const PeakPriceLine({super.key});

  @override
  State<PeakPriceLine> createState() => _PeakPriceLineState();
}

class _PeakPriceLineState extends State<PeakPriceLine> {
  late PeakWindow _w = PeakPricing.current();
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _w = PeakPricing.current());
    });
    // 节假日表按需加载（当年没有就取一次），完成后重算
    Holidays.ensure(_w.now.year).then((_) {
      if (mounted) setState(() => _w = PeakPricing.current());
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  void _openInfo() {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '规则说明',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, __, ___) => const _PeakInfoDialog(),
      transitionBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(scale: curved.drive(Tween(begin: 0.92, end: 1.0)), child: child),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final peak = _w.peak;
    final color = peak ? WhaleColors.warn : WhaleColors.ok;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            _w.label,
            style: TextStyle(
                fontSize: 11, color: color, fontWeight: FontWeight.w600),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 4),
        InkWell(
          onTap: _openInfo,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Icon(Icons.info_outline,
                size: 13, color: color.withOpacity(0.8)),
          ),
        ),
      ],
    );
  }
}

/// 规则说明弹窗：无按钮，点空白处关闭
class _PeakInfoDialog extends StatefulWidget {
  const _PeakInfoDialog();

  @override
  State<_PeakInfoDialog> createState() => _PeakInfoDialogState();
}

class _PeakInfoDialogState extends State<_PeakInfoDialog> {
  late PeakWindow _w = PeakPricing.current();
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _w = PeakPricing.current());
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final peak = _w.peak;
    final color = peak ? WhaleColors.warn : WhaleColors.ok;
    final holiday = Holidays.status.isEmpty ? '未获取，按工作日计算' : Holidays.status;
    return Dialog(
      backgroundColor: WhaleColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 36, vertical: 80),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 左上角大字：软件算出的北京时间，实时走动
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  _w.clock,
                  style: const TextStyle(
                    fontSize: 34,
                    height: 1.0,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    _w.dateLabel,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text('北京时间',
                style: TextStyle(fontSize: 10, color: Colors.grey.shade500)),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(peak ? Icons.local_fire_department : Icons.nightlight_round,
                    size: 14, color: color),
                const SizedBox(width: 4),
                Text(
                  peak ? '当前：高峰时段' : '当前：空闲时段',
                  style: TextStyle(
                      fontSize: 12, color: color, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text('下次切换 ${_w.nextLabel}',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Text(
              '空闲时段价格为高峰时段价格的一半。北京时间周一至周五（不含中国法定节假日）'
              '9:00 - 12:00、14:00 - 18:00 为高峰时段；其余时段，包括周末及中国法定节假日'
              '全天均为空闲时段。',
              style: TextStyle(
                  fontSize: 11.5, height: 1.55, color: Colors.grey.shade800),
            ),
            const SizedBox(height: 8),
            Text(
              '规则来源：DeepSeek 官方定价页。本软件只做提示，不参与计费。',
              style: TextStyle(fontSize: 10, color: Colors.grey.shade500),
            ),
            const SizedBox(height: 10),
            Text(
              '时间来源：系统时钟（未做联网校正）\n节假日表：$holiday',
              style: TextStyle(
                  fontSize: 10, height: 1.5, color: Colors.grey.shade500),
            ),
          ],
        ),
      ),
    );
  }
}
