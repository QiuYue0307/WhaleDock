import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../model/accounting.dart';
import '../theme.dart';

/// 小鲸鱼账本
///
/// 口径为余额观测：余额下降记为消费，余额上升单独记为充值或赠金，两者互不抵消。
/// 不依赖任何令牌，也不读取会话数据。
class AccountingPage extends StatefulWidget {
  final VoidCallback onBack;

  const AccountingPage({super.key, required this.onBack});

  @override
  State<AccountingPage> createState() => _AccountingPageState();
}

class _AccountingPageState extends State<AccountingPage> {
  bool _loading = true;
  DaySummary? _today;
  double _week = 0;
  double _all = 0;
  int _dayCount = 0;
  List<DaySummary> _rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final day = Accounting.beijingDay();
    final today = await Accounting.summary(day);
    final recent = await Accounting.recent(days: 7);
    final total = await Accounting.total();
    if (!mounted) return;
    setState(() {
      _today = today;
      _rows = recent;
      _week = recent.fold<double>(0, (s, d) => s + d.amount);
      _all = total.amount;
      _dayCount = total.dayCount;
      _loading = false;
    });
  }

  String _money(double v) => '¥${v.toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: widget.onBack,
        ),
        title: const Text('小鲸鱼账本'),
      ),
      body: _loading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(height: 10),
                  Text('正在读取账本…',
                      style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                ],
              ),
            )
          : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  _summaryCard(),
                  const SizedBox(height: 12),
                  // 流水明细：官方用量页要看登录态，内嵌反而麻烦，交给浏览器
                  Material(
                    color: WhaleColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => launchUrl(
                        Uri.parse('https://platform.deepseek.com/usage'),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 14),
                        child: Row(
                          children: [
                            Icon(Icons.receipt_long_outlined,
                                size: 18, color: WhaleColors.blue),
                            SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('流水明细',
                                      style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600)),
                                  SizedBox(height: 2),
                                  Text('在官方用量页查看逐条调用记录',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: WhaleColors.textGrey)),
                                ],
                              ),
                            ),
                            Icon(Icons.open_in_new,
                                size: 15, color: WhaleColors.textGrey),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text('近 7 天',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  if (_rows.isEmpty)
                    _emptyHint()
                  else
                    for (final r in _rows) _dayRow(r),
                  const SizedBox(height: 16),
                  Text(
                    '记账采用余额观测口径：每次查询余额时与上一次观测比较，下降部分记为消费，'
                    '上升部分单独记为充值或赠金，两者不相互抵消。因此未打开应用的时间段不会产生记录。',
                    style: TextStyle(fontSize: 11, color: WhaleColors.textGrey, height: 1.5),
                  ),
                ],
              ),
    );
  }

  Widget _summaryCard() {
    final today = _today;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('今日已用',
              style: TextStyle(fontSize: 12, color: WhaleColors.textGrey)),
          const SizedBox(height: 4),
          Text(
            _money(today?.amount ?? 0),
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          if (today != null && today.needsReview) ...[
            const SizedBox(height: 4),
            Text('检测到余额增加，已单独记为充值或赠金',
                style: TextStyle(fontSize: 11, color: WhaleColors.warn)),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _metric('近 7 天', _money(_week)),
              ),
              Expanded(
                child: _metric('累计', _money(_all)),
              ),
              Expanded(
                child: _metric('记账天数', '$_dayCount 天'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
        const SizedBox(height: 2),
        Text(value,
            style:
                const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _dayRow(DaySummary r) {
    final today = Accounting.beijingDay();
    final label = r.day == today ? '今天' : r.day;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 13)),
                if (r.increase > 0)
                  Text('充值或赠金 ${_money(r.increase)}',
                      style: TextStyle(
                          fontSize: 11, color: WhaleColors.textGrey)),
              ],
            ),
          ),
          Text(_money(r.amount),
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _emptyHint() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text('暂无记录。在「选项」中查询余额后开始记账',
          style: TextStyle(fontSize: 12, color: WhaleColors.textGrey)),
    );
  }
}
