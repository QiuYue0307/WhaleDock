import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../model/accounting.dart';
import '../model/provider_account.dart';
import '../model/provider_balance.dart';
import 'about_page.dart';
import 'api_key_help_page.dart';
import 'accounting_page.dart';
import 'backup_page.dart';
import 'diagnose_page.dart';
import 'logs_page.dart';
import 'models_page.dart';
import 'resources_page.dart';
import 'permission_page.dart';
import 'onboarding_page.dart';
import 'storage_page.dart';

import '../container/dsh_service.dart';
import '../container/sensor_hub.dart';
import '../runner.dart';
import '../store.dart';
import '../util/log_archive.dart';
import '../widgets/peak_price_line.dart';
import '../widgets/wave_card.dart';
import '../widgets/whale_quips.dart';
import '../widgets/whale_icon.dart';
import '../theme.dart';
import '../widgets/motion.dart';
import '../version.dart';

/// 设置页：账户、诊断、备份、日志、存储、终端、关于
class SettingsPage extends StatefulWidget {
  final Runner runner;

  /// 当前是否在屏幕上：不在时不要响应摇晃/倒置，否则手机朝下放桌上
  /// 就会触发彩蛋把余额清零
  final bool visible;

  /// 每次切到选项页递增：触发一次静默余额刷新（自动查，不打扰）
  final int refreshTick;
  const SettingsPage({
    super.key,
    required this.runner,
    this.refreshTick = 0,
    this.visible = true,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  String _apiKey = '';
  Balance? _balance;
  // 是否已主动查询过：未查询时余额显示占位符，不显示「读取失败」
  bool _queried = false;
  // 点击鲸鱼后显示的气泡文字
  String? _bubble;
  Timer? _bubbleTimer;
  // 彩蛋：倒置/摇晃手机把碗里的米晃出去，余额显示随之归零，点「查一下」恢复。
  // 触发后锁住，直到手动查询——传感器再触发不会重复
  bool _poked = false;

  // 余额滚动：第一帧显示上次缓存值，查到新值后从旧值滚到新值
  double? _rollFrom;
  double? _rollTo;
  bool _failed = false;

  // 米饭飞散：一次触发序号（每次触发重建动画层）
  int _eggSeq = 0;

  bool _bursting = false;
  String _eggLogPath = '';
  // 查询冷却：1 秒内连点只有第一次真正查询，但每次点击都有按压反馈
  DateTime _lastQueryAt = DateTime.fromMillisecondsSinceEpoch(0);
  // 查询成功且数值未变：数字短促变蓝再回来，作为「查过了」的反馈
  bool _flashOk = false;

  // 彩蛋规则（用户 2026-11-24 定）：触发一次就锁定，点「查一下」才解锁。
  // 不再有冷却时间、也不自动解锁——锁着时 _poke 直接返回，就是这么简单

  // 停在余额卡片上时的定期静默刷新
  Timer? _balanceTicker;
  static const _balancePeriod = Duration(seconds: 60);
  bool _foreground = true;

  // 彩蛋期间实时重力：陀螺仪/加速度计不停更新，米粒跟着手机方向掉
  StreamSubscription<dynamic>? _eggSensors;
  final ValueNotifier<Offset> _eggGravity = ValueNotifier<Offset>(
    const Offset(0, 9.8),
  );

  // 米饭碗的位置：粒子从碗口飞出去
  final GlobalKey _riceKey = GlobalKey();

  // 账户分栏：0 = DSH（主），1..n = 新增的供应商账户
  List<ProviderAccount> _accounts = [];
  int _active = 0;
  final Map<String, ProviderBalance?> _acctBalance = {};
  final Map<String, bool?> _acctTest = {};
  bool _acctBusy = false;

  // 网络：代理地址（空 = 直连，跟随系统 VPN）
  String _proxy = '';


  /// 打开应用后自动启动 DSH（默认开）
  bool _autoStart = true;

  /// 屏幕方向：auto / portrait / landscape，默认竖屏
  String _orientation = 'portrait';

  // 开发者选项：手动指定填充比例，null 表示按余额计算
  double? _devRice;
  bool _loadingBalance = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LogArchive.create('wsens', 'egg').then((p) {
      _eggLogPath = p;
    });
    _loadKey();
    _balanceTicker = Timer.periodic(_balancePeriod, (_) {
      // 只在应用前台、且有 Key 时刷新；彩蛋锁定期间不覆盖
      if (!_foreground || _poked || _apiKey.isEmpty || _loadingBalance) return;
      _refreshBalance(silent: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _balanceTicker?.cancel();
    _eggSensors?.cancel();
    _bubbleTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SettingsPage old) {
    super.didUpdateWidget(old);
    if (old.refreshTick != widget.refreshTick) {
      // 自动静默刷新：只有缓存值变化时数字才滚动；彩蛋锁定期间不覆盖
      _refreshBalance(silent: true);
    }
  }

  Future<void> _applyOrientationPublic() async {
    final list = switch (_orientation) {
      'auto' => DeviceOrientation.values,
      'landscape' => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      _ => const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ],
    };
    await SystemChrome.setPreferredOrientations(list);
  }

  Future<void> _loadKey() async {
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString('deepseek_api_key') ?? '';
    if (!mounted) return;
    final dev = prefs.getInt('dev_rice_fill');
    final zoom = await Store.workbenchZoom();
    final orient = await Store.workbenchOrientation();
    final autoStart = await Store.autoStart();
    final orientation = await Store.screenOrientation();
    if (!mounted) return;
    final accounts = await AccountStore.load();
    final proxy = await Store.proxy();
    final cached = await Store.cachedBalance();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _proxy = proxy;
      _autoStart = autoStart;
      _orientation = orientation;
      _apiKey = key;
      _devRice = (dev != null && dev >= 0) ? dev / 100 : null;
      if (cached != null) {
        _balance = Balance(
          total: cached.total,
          granted: '0',
          toppedUp: '0',
          currency: cached.currency,
          available: true,
        );
        _rollFrom = double.tryParse(cached.total);
        _rollTo = _rollFrom;
        _queried = true;
      }
    });
    // 进页面自动静默刷新一次：省掉每次都要手动点
    if (key.isNotEmpty) _refreshBalance(silent: true);
  }

  /// 查询余额
  ///
  /// - silent=true（自动）：进页面时静默刷新，不打断用户；彩蛋锁定期间不覆盖
  /// - 手动：只在彩蛋触发后出现，点了才恢复真余额并重新滚动
  Future<void> _refreshBalance({bool silent = false}) async {
    // 解锁必须发生在 Key 检查之前：Key 读空时点「查一下」什么都不做，
    // 彩蛋会永久锁在 _poked=true —— 这正是「查完再也触发不了」的原因
    if (!silent && _poked) {
      setState(() {
        _poked = false;
        _bursting = false;
      });
      _stopEggGravity();
      _eggLog('解锁');
    }
    if (_apiKey.isEmpty) return;
    if (silent && _poked) return;
    // 60 秒轮询、切 tab、手动查询三条路都可能同时触发：在飞就不再叠一次
    if (_loadingBalance) return;
    setState(() => _loadingBalance = true);
    final b = await widget.runner.balance(_apiKey);
    if (!mounted) return;
    final next = double.tryParse(b?.total ?? '');
    // 查询失败：保持上一次的数字不动，不提示失败、不滚到 0。
    // 之前这里把 null 直接写进 _rollTo，界面就「莫名其妙清零」了
    if (next == null) {
      setState(() {
        _loadingBalance = false;
        _failed = true;
        // 解锁后先清成 0 的显示要回滚：查询失败时不能停在 0.00
        _rollFrom = _rollTo;
      });
      // 自动查询失败不打断用户，只在卡片里留一句状态；手动按「查询」才提示
      if (!silent) {
        _showWhaleNotice('余额未获取', '请检查网络或 API Key 后重试');
      }
      return;
    }
    // 余额没变：from 与 to 相同，滚动组件内部差值为 0，既不滚也不冒出 ± 数字
    setState(() {
      _rollFrom = _rollTo ?? next;
      _rollTo = next;
      _balance = b;
      _loadingBalance = false;
      _queried = true;
      _failed = false;
    });
    await Accounting.observe(balance: next, currency: b!.currency);
    await Store.cacheBalance(b.total, b.currency);
    await _checkWhaleAlerts(next);
    // 余额变化只用卡片动画表达，不弹提示：差值跨了用户不知情的时间段，
    // 当成「本轮消耗」会误报，弹出来反而添乱
  }

  /// 点「查询」：解锁 + 查询 + 反馈
  ///
  /// 1 秒冷却只作用于「真正发请求」；点击本身每次都有效果（按压 + 变色）
  Future<void> _eggQuery() async {
    final now = DateTime.now();
    if (now.difference(_lastQueryAt) < const Duration(seconds: 1)) {
      setState(() => _flashOk = true);
      Timer(const Duration(milliseconds: 400), () {
        if (mounted) setState(() => _flashOk = false);
      });
      return;
    }
    _lastQueryAt = now;
    // 彩蛋锁定中：从 0 滚回真值，这是刻意的过渡
    if (_poked) _rollFrom = 0;
    await _refreshBalance();
  }

  /// 余额预警与今日预算：超过阈值弹一次，同一状态不重复弹
  Future<void> _checkWhaleAlerts(double balance) async {
    final p = await SharedPreferences.getInstance();
    final alertOn = p.getBool('whale_alert_on') ?? false;
    final alertVal = p.getDouble('whale_alert_value') ?? 5.0;
    final budgetOn = p.getBool('whale_budget_on') ?? false;
    final budgetVal = p.getDouble('whale_budget_value') ?? 3.0;

    if (alertOn && balance < alertVal) {
      final fired = p.getBool('whale_alert_fired') ?? false;
      if (!fired) {
        await p.setBool('whale_alert_fired', true);
        _showWhaleNotice(
          '余额不多了',
          '当前余额 ${balance.toStringAsFixed(2)}，低于设定值 ${alertVal.toStringAsFixed(2)}',
        );
      }
    } else {
      await p.setBool('whale_alert_fired', false);
    }

    if (budgetOn) {
      final sum = await Accounting.summary(Accounting.beijingDay());
      final today = sum?.decrease;
      if (today != null && today > budgetVal) {
        final fired = p.getBool('whale_budget_fired') ?? false;
        if (!fired) {
          await p.setBool('whale_budget_fired', true);
          _showWhaleNotice(
            '今日预算用完了',
            '今天已用 ${today.toStringAsFixed(2)}，预算 ${budgetVal.toStringAsFixed(2)}',
          );
        }
      } else {
        await p.setBool('whale_budget_fired', false);
      }
    }
  }

  void _showWhaleNotice(String title, String body) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: Text(body, style: const TextStyle(fontSize: 13, height: 1.5)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 彩蛋事件记录：只写日志归档，界面不打扰
  void _eggLog(String msg) {
    try {
      LogArchive.append(
        _eggLogPath,
        '${DateTime.now().toIso8601String()} $msg\n',
      );
    } catch (_) {}
  }

  /// 彩蛋触发：倒置或剧烈摇晃 → 掉饭 + 一句气泡 + 上锁
  ///
  /// 规则只有一条（用户定的）：**查询之前不能重复触发**。
  /// 所以这里没有去抖、没有冷却、没有"稳定多久才算"——第一次触发就上锁，
  /// 锁住期间任何动作直接返回；点「查一下」解锁后才能再来一次。
  void _poke(double ax, double ay) {
    if (_poked) return;
    if (!widget.visible) return; // 不在这一页时不响应，避免桌上误触
    setState(() {
      _poked = true;
      _bubble = WhaleQuips.pickEgg();
      _eggGravity.value = Offset(ax, ay);
      _eggSeq++;
      _bursting = true;
    });
    _listenEggGravity();
    _bubbleTimer?.cancel();
    _bubbleTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _bubble = null);
    });
  }

  /// 彩蛋期间订阅加速度计：米粒的重力方向跟随手机姿态实时变化
  /// （WaveCard 自己也订阅同一个广播流，两者互不干扰）
  void _listenEggGravity() {
    _eggSensors?.cancel();
    try {
      SensorHub.instance.start();
      _eggSensors = SensorHub.instance.raw.listen((dynamic event) {
        final map = event is Map ? event : null;
        if (map == null) return;
        if (map['type']?.toString() != 'accel') return;
        final x = (map['x'] as num?)?.toDouble() ?? 0;
        final y = (map['y'] as num?)?.toDouble() ?? 0;
        // 合加速度过小（自由落体/没数据）时保留上一次方向
        if (x.abs() + y.abs() < 0.5) return;
        _eggGravity.value = Offset(x, y);
      }, onError: (_) {});
    } catch (_) {}
  }

  void _stopEggGravity() {
    _eggSensors?.cancel();
    _eggSensors = null;
  }

  /// 点击鲸鱼：冒出一句随机预设文字，3 秒后自动收起
  void _sayQuip() {
    _bubbleTimer?.cancel();
    setState(() => _bubble = WhaleQuips.pick());
    _bubbleTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _bubble = null);
    });
  }

  void _openAccounting() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AccountingPage(onBack: () => Navigator.of(context).pop()),
      ),
    );
  }

  Future<void> _saveKey() async {
    final controller = TextEditingController(text: _apiKey);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'API Key',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                '用于启动 DSH 引擎与查询余额的 DeepSeek 密钥',
                style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                obscureText: false,
                autofocus: true,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: 'sk-...',
                  filled: true,
                  fillColor: WhaleColors.bg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // 小字号链接样式，与登录表单保持一致
              GestureDetector(
                onTap: () {
                  Navigator.pop(ctx);
                  // 二级页而不是弹窗：步骤要能照着做，弹窗一半就被误关
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ApiKeyHelpPage(),
                    ),
                  );
                },
                child: Text(
                  '获取 API Key',
                  style: TextStyle(fontSize: 12, color: WhaleColors.blue),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, controller.text.trim()),
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (value == null || value.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('deepseek_api_key', value);
    if (!mounted) return;
    // 保存后仅展示卡片，由用户点击「查询」再请求，避免每次进入页面都发起网络请求
    setState(() {
      _apiKey = value;
      _balance = null;
      _queried = false;
    });
    // 容器就绪时把 Key 同步进去，部署后 DSH 可直接对话，无需再手动写入
    final pushed = await RealRunner.pushApiKey();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            pushed.ok ? 'API Key 已写入运行环境' : 'API Key 已保存，运行环境就绪后自动写入',
          ),
          duration: const Duration(milliseconds: 1800),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// 余额图标的填充比例
  ///
  /// 采用对数映射（50 元封顶）：线性刻度下几元的充值在视觉上几乎没有变化，
  /// 对数映射能同时保留小额与大额的区分度
  double _riceFill() {
    if (_devRice != null) return _devRice!;
    final v = double.tryParse(_balance?.total ?? '') ?? 0;
    if (v <= 0) return 0.04;
    final fill = math.log(1 + v) / math.log(1 + 50);
    return fill.clamp(0.08, 1.0);
  }

  /// 新增/编辑供应商账户：三栏（自定义名称 / 模型提供商 / API Key）
  Future<void> _openAddAccount({ProviderAccount? existing}) async {
    final result = await Navigator.of(context).push<ProviderAccount>(
      MaterialPageRoute<ProviderAccount>(
        builder: (_) => _AccountEditPage(existing: existing),
      ),
    );
    if (result == null || !mounted) return;
    final list = List<ProviderAccount>.from(_accounts);
    final idx = list.indexWhere((e) => e.id == result.id);
    if (idx >= 0) {
      list[idx] = result;
    } else {
      list.add(result);
    }
    await AccountStore.save(list);
    if (!mounted) return;
    setState(() {
      _accounts = list;
      _active = list.indexWhere((e) => e.id == result.id) + 1;
    });
    _loadAccountData(result);
  }

  /// 依赖是否齐：目前只有本地推理类的账户需要额外组件，云端直连本身就是齐的
  bool _depsReady(ProviderAccount a) =>
      a.baseUrl.trim().isNotEmpty || a.provider.contains('llama');

  /// 缺依赖就给一个明确的下载入口，并说清楚下完要回首页启动
  Future<void> _ensureProviderDeps(ProviderAccount a) async {
    if (_depsReady(a)) {
      _toast('依赖已就绪，回首页卡片启动');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('缺少运行组件'),
        content: Text(
          '${a.name} 需要先下载运行组件（约 1GB），下载完成后在「鲸坞」首页用卡片启动。',
          style: const TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('去下载'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => ResourcesPage(onBack: () => Navigator.of(ctx).pop()),
      ),
    );
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(milliseconds: 1500),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _removeAccount(int index) async {
    if (index < 0 || index >= _accounts.length) return;
    final acc = _accounts[index];
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除账户'),
        content: Text('确定删除「${acc.name}」吗？只删除本地保存的 Key，不影响平台上的账户'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final list = List<ProviderAccount>.from(_accounts)..removeAt(index);
    await AccountStore.save(list);
    if (!mounted) return;
    setState(() {
      _accounts = list;
      _active = 0;
    });
  }

  /// 拉取某个供应商账户的可用性与余额（都走最便宜的接口）
  Future<void> _loadAccountData(ProviderAccount a) async {
    setState(() => _acctBusy = true);
    bool? ok;
    ProviderBalance? bal;
    try {
      ok = await testProviderConnection(a);
      if (ok) bal = await fetchProviderBalance(a);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _acctBusy = false;
      _acctTest[a.id] = ok;
      _acctBalance[a.id] = bal;
    });
  }

  /// 代理地址：http://127.0.0.1:7890 这类本地代理；空 = 直连（跟随系统 VPN）
  Future<void> _editProxy() async {
    final ctl = TextEditingController(text: _proxy);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('网络代理'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctl,
              decoration: const InputDecoration(
                hintText: 'http://127.0.0.1:7890',
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '留空 = 直连（跟随手机 VPN 的系统级分流）。'
              '填了只会让「应用内请求与下载脚本」走这个代理，不改系统设置',
              style: TextStyle(
                fontSize: 11,
                color: WhaleColors.textGrey,
                height: 1.5,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('清除'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (v == null || !mounted) return;
    await Store.setProxy(v);
    if (!mounted) return;
    setState(() => _proxy = v);
    _toastMsg(v.isEmpty ? '已改为直连' : '代理已保存：$v');
  }

  void _toastMsg(String msg) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, style: const TextStyle(fontSize: 12)),
          duration: const Duration(milliseconds: 1800),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// 工作台设置做成二级页，与其他设置项一致
  /// 主题三选：浅色 / 深色 / 跟随系统（与主流软件的选项一致）
  /// 账户区：只保留可操作的信息，大头像鲸鲸卡不再出现在选项页
  Widget _accountCompact() {
    final hasAcct = _accounts.isNotEmpty;
    final acct = hasAcct ? _accounts[_active > 0 ? _active - 1 : 0] : null;
    final bal = _balance;
    final balanceText = _poked
        ? '¥0.00'
        : (bal == null ? '点按查询' : '¥${bal.total}');
    return _Section(
      title: '账户',
      children: [
        _SimpleRow(
          icon: Icons.account_balance_wallet_outlined,
          title: acct?.name ?? '尚未配置账户',
          subtitle: _loadingBalance ? '正在查询余额' : balanceText,
          onTap: () => _refreshBalance(),
        ),
        _SimpleRow(
          icon: Icons.vpn_key_outlined,
          title: 'API Key',
          subtitle: _apiKey.isEmpty ? '未填写' : '已填写（点按修改）',
          onTap: _saveKey,
        ),
        _SimpleRow(
          icon: Icons.receipt_long_outlined,
          title: '账本',
          subtitle: '按余额观测的日 / 周 / 累计消费',
          onTap: _openAccounting,
        ),
        _SimpleRow(
          icon: Icons.hub_outlined,
          title: '模型路由',
          subtitle: '把供应商账户变成 DSH 的路由配置',
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const ModelsPage())),
        ),
      ],
    );
  }

  /// 模型与路由：给 DSH 指定每个供应商用哪个模型
  Widget _modelSection() => _Section(
        title: '模型',
        children: [
          _SimpleRow(
            icon: Icons.hub_outlined,
            title: '模型与路由',
            subtitle: '指定各供应商用哪个模型；改完需重启引擎',
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const ModelsPage())),
          ),
        ],
      );

  Future<void> _pickAppearance() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('明暗',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ),
            for (final m in [
              (WhaleThemeMode.system, '跟随系统'),
              (WhaleThemeMode.light, '浅色'),
              (WhaleThemeMode.dark, '深色'),
            ])
              ListTile(
                dense: true,
                leading: Icon(
                  m.$1 == WhaleTheme.mode.value
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 20,
                  color: WhaleColors.blue,
                ),
                title: Text(m.$2, style: const TextStyle(fontSize: 14)),
                onTap: () async {
                  WhaleTheme.mode.value = m.$1;
                  await Store.setThemeMode(m.$1.name);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
            const Divider(height: 1),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('强调色',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ),
            Wrap(
              spacing: 14,
              runSpacing: 10,
              children: [
                for (final a in whaleAccents)
                  GestureDetector(
                    onTap: () async {
                      WhaleTheme.accent.value = a;
                      await Store.setThemeAccent(a.id);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: a.color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: a.id == WhaleTheme.accent.value.id
                              ? WhaleColors.textPrimary
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAccent() async {
    final picked = await showModalBottomSheet<WhaleAccent>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                '主题颜色',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
            for (final a in whaleAccents)
              ListTile(
                leading: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: a.color,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                title: Text(a.name, style: const TextStyle(fontSize: 14)),
                trailing: a.id == WhaleTheme.accent.value.id
                    ? Icon(Icons.check, size: 18, color: WhaleColors.ok)
                    : null,
                onTap: () => Navigator.of(ctx).pop(a),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    WhaleTheme.accent.value = picked;
    await Store.setThemeAccent(picked.id);
  }

  Future<void> _pickTheme() async {
    final picked = await showModalBottomSheet<WhaleThemeMode>(
      context: context,
      backgroundColor: WhaleColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '主题',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            for (final (mode, label) in [
              (WhaleThemeMode.light, '浅色'),
              (WhaleThemeMode.dark, '深色'),
              (WhaleThemeMode.system, '跟随系统'),
            ])
              ListTile(
                dense: true,
                title: Text(label, style: const TextStyle(fontSize: 14)),
                trailing: WhaleTheme.mode.value == mode
                    ? Icon(Icons.check, size: 18, color: WhaleColors.blue)
                    : null,
                onTap: () => Navigator.of(ctx).pop(mode),
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (picked == null) return;
    await Store.setThemeMode(switch (picked) {
      WhaleThemeMode.light => 'light',
      WhaleThemeMode.dark => 'dark',
      WhaleThemeMode.system => 'system',
    });
    WhaleTheme.mode.value = picked;
    if (mounted) setState(() {});
  }

  Future<void> _openExternal(String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未找到可用的浏览器')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = SafeArea(
      top: true,
      bottom: false,
      child: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        const Text(
          '选项',
          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 16),
        _AccountTabs(
          accounts: _accounts,
          active: _active,
          onSelect: (i) {
            setState(() => _active = i);
            if (i > 0) {
              _loadAccountData(_accounts[i - 1]);
            } else {
              // 切回余额卡片就同步一次：用户看到的数字应当是此刻的
              _refreshBalance(silent: true);
            }
          },
          onAdd: _openAddAccount,
        ),
        const SizedBox(height: 8),
        if (_active == 0)
          _accountCompact()
        else
          _ProviderCard(
            account: _accounts[_active - 1],
            balance: _acctBalance[_accounts[_active - 1].id],
            connected: _acctTest[_accounts[_active - 1].id],
            busy: _acctBusy,
            onTest: () => _loadAccountData(_accounts[_active - 1]),
            onEdit: () => _openAddAccount(existing: _accounts[_active - 1]),
            // 卡片只负责「把缺的东西装齐」，启停与对话都在首页那套里
            onChat: () => _ensureProviderDeps(_accounts[_active - 1]),
            onChatLabel: _depsReady(_accounts[_active - 1]) ? '已就绪' : '下载依赖',
            onRemove: () => _removeAccount(_active - 1),
          ),
        const SizedBox(height: 16),
        _modelSection(),
        const SizedBox(height: 16),
        _Section(
          title: '外观',
          children: [
            _SimpleRow(
              icon: Icons.palette_outlined,
              title: '外观与主题',
              subtitle: switch (WhaleTheme.mode.value) {
                WhaleThemeMode.light => '浅色',
                WhaleThemeMode.dark => '深色',
                WhaleThemeMode.system => '跟随系统',
              },
              onTap: _pickAppearance,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '权限',
          children: [
            _SimpleRow(
              icon: Icons.verified_user_outlined,
              title: '系统权限',
              subtitle: '各项功能用到的系统权限，可逐项查看与补开',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PermissionPage()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '启动与交互',
          children: [
            _ToggleRow(
              icon: Icons.power_settings_new,
              title: '打开应用自动启动 DSH',
              subtitle: _autoStart ? '开屏期间就把引擎起起来，进来就能用' : '手动在首页卡片上启动',
              value: _autoStart,
              onChanged: (v) async {
                setState(() => _autoStart = v);
                await Store.setAutoStart(v);
              },
            ),
            _SimpleRow(
              icon: Icons.screen_rotation_outlined,
              title: '屏幕方向',
              subtitle: switch (_orientation) {
                'auto' => '跟随系统旋转',
                'landscape' => '锁定横屏',
                _ => '锁定竖屏',
              },
              onTap: () async {
                final v = await showModalBottomSheet<String>(
                  context: context,
                  showDragHandle: true,
                  builder: (ctx) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (id, label) in const [
                          ('auto', '跟随系统'),
                          ('portrait', '竖屏'),
                          ('landscape', '横屏'),
                        ])
                          ListTile(
                            leading: Icon(
                              id == _orientation
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_off,
                              color: WhaleColors.blue,
                            ),
                            title: Text(label),
                            onTap: () => Navigator.of(ctx).pop(id),
                          ),
                      ],
                    ),
                  ),
                );
                if (v == null || !mounted) return;
                setState(() => _orientation = v);
                await Store.setScreenOrientation(v);
                await _applyOrientationPublic();
              },
            ),
            _SimpleRow(
              icon: Icons.auto_awesome_outlined,
              title: '新手引导',
              subtitle: '重看权限与运行环境搭建说明',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      OnboardingPage(onDone: () => Navigator.of(context).pop()),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '网络',
          children: [
            _SimpleRow(
              icon: Icons.lan_outlined,
              title: '代理地址',
              subtitle: _proxy.isEmpty ? '直连（跟随系统 VPN）' : _proxy,
              onTap: _editProxy,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '数据',
          children: [
            _SimpleRow(
              icon: Icons.health_and_safety_outlined,
              title: '诊断',
              subtitle: '环境检查',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const DiagnosePage()),
              ),
            ),
            _SimpleRow(
              icon: Icons.backup_outlined,
              title: '备份恢复',
              subtitle: '配置备份',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const BackupPage()),
              ),
            ),
            _SimpleRow(
              icon: Icons.description_outlined,
              title: '日志',
              subtitle: '历史运行日志',
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => const LogsPage())),
            ),
            _SimpleRow(
              icon: Icons.storage_outlined,
              title: '存储',
              subtitle: '占用与清理',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const StoragePage()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '关于',
          children: [
            _SimpleRow(
              icon: Icons.info_outline,
              title: '关于鲸坞',
              subtitle: '版本与开源说明',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AboutPage()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Center(
          child: Text(
            kAppBuild > 0
                ? 'v$kAppVersion · build $kAppBuild'
                : 'v$kAppVersion',
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
          ),
        ),
      ],
      ),
    );
    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: content,
          ),
        ),
        if (_bursting)
          Positioned.fill(
            child: IgnorePointer(
              child: _RiceBurst(
                key: ValueKey(_eggSeq),
                bowlKey: _riceKey,
                gravity: _eggGravity,
                onDone: () {
                  _stopEggGravity();
                  if (mounted) setState(() => _bursting = false);
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Section({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    // 全是「进二级页」的入口时排成两列小卡，省一半高度；有开关/输入就保持列表
    final allNav = children.isNotEmpty && children.every((c) => c is _SimpleRow);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12,
              color: WhaleColors.textGrey,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
        ),
        if (allNav)
          LayoutBuilder(
            builder: (context, constraints) {
              final full = constraints.maxWidth;
              final half = (full - 8) / 2;
              final single = children.length == 1;
              final odd = children.length.isOdd;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < children.length; i++)
                    AppearOnce(
                      index: i,
                      child: SizedBox(
                        width: single || (odd && i == children.length - 1)
                            ? full
                            : half,
                        child: Material(
                          color: WhaleColors.surface,
                          borderRadius: BorderRadius.circular(12),
                          clipBehavior: Clip.antiAlias,
                          child: Pressable(child: children[i]),
                        ),
                      ),
                    ),
                ],
              );
            },
          )
        else
          Material(
            color: WhaleColors.surface,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  children[i],
                  if (i != children.length - 1)
                    const Divider(height: 1, indent: 52, endIndent: 12),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  const _Row({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 20, color: WhaleColors.blue),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// 开关型设置行：与 _SimpleRow 同一套排版，右侧换成开关
class _ToggleRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _ToggleRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 20, color: WhaleColors.blue),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      color: WhaleColors.textPrimary,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 12,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _SimpleRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  const _SimpleRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 20, color: WhaleColors.blue),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 14)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 11,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: WhaleColors.textGrey),
          ],
        ),
      ),
    );
  }
}

/// 账户区：未配置时仅一行 API Key；配置后展示余额卡片
class _AccountSection extends StatelessWidget {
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

  const _AccountSection({
    required this.riceFill,
    required this.apiKey,
    required this.balance,
    required this.loading,
    required this.queried,
    required this.failed,
    required this.rollFrom,
    required this.rollTo,
    required this.zeroed,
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
              borderRadius: BorderRadius.circular(16),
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
                    '账户卡片',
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
                riceFill: zeroed ? 0 : riceFill,
                onTapCharacter: onTapCharacter,
                onShake: onPoke,
                bubbleText: bubbleText,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 米饭由空碗生长至当前额度对应的量
                        TweenAnimationBuilder<double>(
                          tween: Tween<double>(begin: 0, end: riceFill),
                          duration: const Duration(milliseconds: 900),
                          curve: Curves.easeOutCubic,
                          builder: (context, v, _) =>
                              RiceBowl(key: riceKey, fill: v, size: 40),
                        ),
                        const SizedBox(width: 10),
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
                        padding: const EdgeInsets.only(
                          right: WaveCard.whaleSize - 4,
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

/// 余额数值：第一帧显示上次缓存值，查到新值后从旧值滚动到新值；
/// 同时右上角冒出变化数字（花掉红 -x / 充值绿 +x），随滚动淡出右上飘走
class _BalanceValue extends StatelessWidget {
  final double? from;
  final double? to;
  final String currency;
  final bool loading;
  final bool failed;
  final bool flashOk;

  const _BalanceValue({
    required this.from,
    required this.to,
    required this.currency,
    required this.loading,
    required this.failed,
    this.flashOk = false,
  });

  @override
  Widget build(BuildContext context) {
    // 三种状态统一字号，避免状态切换时卡片高度跳动
    // 常态就是深色：显式写死，不能靠继承（继承到的是海洋底那套白色）
    final big = TextStyle(
      fontSize: 28,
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
              child: Text('${val.toStringAsFixed(2)} $currency'),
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

/// 一碗米飞散：按手机倾斜/摇晃方向飞出去（倒置时向屏幕上方），
/// 米是粘在一起的一片——每撮米近距离聚在一起、整撮一起飞；
/// 材质沿用碗里的米（白底浅蓝描边），不弹地，飞出页面就消失。
///
/// 彩蛋期间重力方向跟着陀螺仪/加速度计实时变化：手机怎么转，米就怎么掉
class _RiceBurst extends StatefulWidget {
  final GlobalKey bowlKey;

  /// 实时重力（屏幕坐标，来自加速度计）：初速与方向都按它算
  final ValueListenable<Offset> gravity;
  final VoidCallback onDone;

  const _RiceBurst({
    super.key,
    required this.bowlKey,
    required this.gravity,
    required this.onDone,
  });

  @override
  State<_RiceBurst> createState() => _RiceBurstState();
}

/// 一粒米：位置/速度（相对碗口），大小、转角与自旋
class _Grain {
  Offset p;
  Offset v;
  double rot;
  final double spin;
  final double size;
  final double aspect; // 长宽比也不一样，米粒才不会像一板砖
  bool dead = false;
  _Grain(this.p, this.v, this.rot, this.spin, this.size, this.aspect);
}

class _RiceBurstState extends State<_RiceBurst>
    with SingleTickerProviderStateMixin {
  static const _duration = 3.2; // 含末尾淡出
  static const _gravityScale = 50.0; // 9.8 m/s² → 约 500 px/s²（慢一点但不飘）

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  final List<_Grain> _grains = [];
  Offset _origin = Offset.zero;
  Size _size = Size.zero;
  double _lastT = 0;
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    _c.addListener(_step);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _computeOrigin();
      _spawn();
      _c.forward().whenComplete(() {
        if (mounted) widget.onDone();
      });
    });
  }

  void _computeOrigin() {
    final box = widget.bowlKey.currentContext?.findRenderObject() as RenderBox?;
    final layer = context.findRenderObject() as RenderBox?;
    if (box == null || layer == null) return;
    final g = box.localToGlobal(Offset.zero);
    _size = layer.size;
    _origin =
        layer.globalToLocal(g) +
        Offset(box.size.width / 2, box.size.height * 0.55);
  }

  void _spawn() {
    var dir = widget.gravity.value;
    if (dir.distance < 1) dir = const Offset(0, 9.8);
    final m = dir.distance;
    final ux = dir.dx / m;
    final uy = dir.dy / m;
    final rnd = math.Random();
    // 6 撮，每撮 4~7 粒米紧密粘在一起，整撮朝同一方向飞
    for (var c = 0; c < 8; c++) {
      final speed = 130 + rnd.nextDouble() * 170;
      final jx = (rnd.nextDouble() - 0.5) * 60;
      final jy = (rnd.nextDouble() - 0.5) * 60;
      final cx = (rnd.nextDouble() - 0.5) * 16;
      final cy = (rnd.nextDouble() - 0.5) * 10;
      final n = 4 + rnd.nextInt(4);
      for (var g = 0; g < n; g++) {
        _grains.add(
          _Grain(
            Offset(
              cx + (rnd.nextDouble() - 0.5) * 6,
              cy + (rnd.nextDouble() - 0.5) * 4,
            ),
            Offset(ux * speed + jx, uy * speed + jy),
            rnd.nextDouble() * math.pi,
            (rnd.nextDouble() - 0.5) * 6,
            (2.6 + math.pow(rnd.nextDouble(), 2) * 5.4).toDouble(),
            1.25 + rnd.nextDouble() * 0.7,
          ),
        );
      }
    }
  }

  /// 每帧推进：速度累加重力（实时方向），位置累加速度；飞出页面就停
  void _step() {
    final t = _c.value * _duration;
    var dt = t - _lastT;
    _lastT = t;
    if (dt <= 0) return;
    if (dt > 0.1) dt = 0.1; // 掉帧保护，避免一帧飞太远
    final g = widget.gravity.value * _gravityScale;
    for (final gr in _grains) {
      if (gr.dead) continue;
      gr.v = gr.v + g * dt;
      gr.p = gr.p + gr.v * dt;
      gr.rot += gr.spin * dt;
      final px = _origin.dx + gr.p.dx;
      final py = _origin.dy + gr.p.dy;
      if (px < -60 ||
          px > _size.width + 60 ||
          py < -60 ||
          py > _size.height + 60) {
        gr.dead = true;
      }
    }
    _tick++;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => CustomPaint(
        size: _size,
        painter: _RiceBurstPainter(
          grains: _grains,
          origin: _origin,
          tick: _tick,
          // 最后 25% 整体淡出：米粒慢慢褪掉，而不是突然消失
          fade: 1 - ((_c.value - 0.75) / 0.25).clamp(0.0, 1.0),
        ),
      ),
    );
  }
}

class _RiceBurstPainter extends CustomPainter {
  final List<_Grain> grains;
  final Offset origin;
  final int tick;
  final double fade;

  _RiceBurstPainter({
    required this.grains,
    required this.origin,
    required this.tick,
    this.fade = 1,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 卡片底是白的，所以靠淡蓝描边与投影区分边界，而不是把米染色：
    // 棕色描边会脏，米粒本身保持白米。
    final shadow = Paint()
      ..color = const Color(0x1A000000).withOpacity(0.10 * fade)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
    final fill = Paint()..color = Colors.white.withOpacity(fade);
    final stroke = Paint()
      ..color = const Color(0xFFA9BEF0).withOpacity(fade)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final g in grains) {
      if (g.dead) continue;
      canvas.save();
      canvas.translate(origin.dx + g.p.dx, origin.dy + g.p.dy);
      canvas.rotate(g.rot);
      final r = Rect.fromCenter(
        center: Offset.zero,
        width: g.size * g.aspect,
        height: g.size,
      );
      canvas.drawOval(r.shift(const Offset(0, 1.2)), shadow);
      canvas.drawOval(r, fill);
      canvas.drawOval(r, stroke);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _RiceBurstPainter old) =>
      old.tick != tick || old.fade != fade;
}

/// 账户分栏：最左固定 DSH（主人），右侧是新增的供应商账户，末尾加号
class _AccountTabs extends StatelessWidget {
  final List<ProviderAccount> accounts;
  final int active;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  const _AccountTabs({
    required this.accounts,
    required this.active,
    required this.onSelect,
    required this.onAdd,
  });

  /// 选择标签：选中只变底色，不带对勾（对勾看起来像多选/完成状态）
  Widget _tab(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected
            ? WhaleColors.blue.withOpacity(0.16)
            : WhaleColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected
                    ? WhaleColors.blue.withOpacity(0.45)
                    : WhaleColors.divider,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? WhaleColors.blue : WhaleColors.textGrey,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _tab('DSH', active == 0, () => onSelect(0)),
          for (var i = 0; i < accounts.length; i++)
            _tab(accounts[i].name, active == i + 1, () => onSelect(i + 1)),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _tab('＋ 添加', false, onAdd),
          ),
        ],
      ),
    );
  }
}

/// 通用供应商账户卡片：名称/提供商/打码 Key/连接状态/余额
class _ProviderCard extends StatelessWidget {
  final ProviderAccount account;
  final ProviderBalance? balance;
  final bool? connected;
  final bool busy;
  final VoidCallback onTest;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
  final VoidCallback onChat;
  final String onChatLabel;

  const _ProviderCard({
    required this.account,
    required this.balance,
    required this.connected,
    required this.busy,
    required this.onTest,
    required this.onEdit,
    required this.onRemove,
    required this.onChat,
    this.onChatLabel = '安装依赖',
  });

  String _mask(String k) {
    if (k.isEmpty) return '未填写';
    if (k.length <= 10) return '••••';
    return '${k.substring(0, 6)}…${k.substring(k.length - 4)}';
  }

  @override
  Widget build(BuildContext context) {
    final ok = connected;
    final statusColor = ok == null
        ? WhaleColors.textGrey
        : (ok ? WhaleColors.ok : WhaleColors.danger);
    final statusText = ok == null
        ? '未测试'
        : (ok ? 'Key 有效' : '连接失败（检查 Key/网络/代理）');
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 200),
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 16),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WhaleColors.blue.withOpacity(0.25)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.smart_toy_outlined, size: 20, color: WhaleColors.blue),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      account.name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      account.provider,
                      style: TextStyle(
                        fontSize: 11,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ],
                ),
              ),
              if (busy)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (balance != null)
                Text(
                  '${balance!.total} ${balance!.currency}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                ok == true
                    ? Icons.check_circle_outline
                    : (ok == false
                          ? Icons.error_outline
                          : Icons.circle_outlined),
                size: 14,
                color: statusColor,
              ),
              const SizedBox(width: 6),
              Text(
                statusText,
                style: TextStyle(fontSize: 11, color: statusColor),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Key：${_mask(account.apiKey)}',
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
          ),
          if (account.baseUrl.isNotEmpty)
            Text(
              '接口：${account.baseUrl}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10, color: WhaleColors.textGrey),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton(
                onPressed: busy ? null : onTest,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('测试连接', style: TextStyle(fontSize: 12)),
              ),
              TextButton(
                onPressed: onChat,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(onChatLabel, style: const TextStyle(fontSize: 12)),
              ),
              TextButton(
                onPressed: onEdit,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('更换 Key', style: TextStyle(fontSize: 12)),
              ),
              const Spacer(),
              TextButton(
                onPressed: onRemove,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: WhaleColors.danger,
                ),
                child: const Text('删除', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 添加/编辑供应商账户：整页表单（键盘只顶起页面，不会挤压对话框）
class _AccountEditPage extends StatefulWidget {
  final ProviderAccount? existing;
  const _AccountEditPage({this.existing});

  @override
  State<_AccountEditPage> createState() => _AccountEditPageState();
}

class _AccountEditPageState extends State<_AccountEditPage> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _prov = TextEditingController(
    text: widget.existing?.provider ?? '',
  );
  late final TextEditingController _key = TextEditingController(
    text: widget.existing?.apiKey ?? '',
  );
  late String _url = widget.existing?.baseUrl ?? '';

  @override
  void dispose() {
    _name.dispose();
    _prov.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _pickProvider() async {
    final i = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (var i = 0; i < kProviderPresets.length; i++)
              ListTile(
                dense: true,
                title: Text(
                  kProviderPresets[i].name,
                  style: const TextStyle(fontSize: 13),
                ),
                subtitle: kProviderPresets[i].baseUrl.isEmpty
                    ? null
                    : Text(
                        kProviderPresets[i].baseUrl,
                        style: const TextStyle(fontSize: 10),
                      ),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (i == null || !mounted) return;
    setState(() {
      _prov.text = kProviderPresets[i].name;
      _url = kProviderPresets[i].baseUrl;
    });
  }

  void _save() {
    final name = _name.text.trim();
    final prov = _prov.text.trim();
    final key = _key.text.trim();
    if (prov.isEmpty || key.isEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('请填写模型提供商和 API Key'),
            duration: Duration(milliseconds: 1600),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }
    var base = _url;
    for (final p in kProviderPresets) {
      if (p.name == prov) base = p.baseUrl;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    Navigator.pop(
      context,
      ProviderAccount(
        id: widget.existing?.id ?? 'acc-$now',
        name: name.isEmpty ? prov : name,
        provider: prov,
        baseUrl: base,
        apiKey: key,
        createdAt: widget.existing?.createdAt ?? now,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: Text(
          widget.existing == null ? '添加账户' : '编辑账户',
          style: const TextStyle(fontSize: 18),
        ),
        actions: [TextButton(onPressed: _save, child: const Text('保存'))],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: '自定义名称',
              hintText: '显示在顶部，例如「Claude」',
              filled: true,
              fillColor: WhaleColors.surface,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _prov,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: '模型提供商',
              hintText: '例如 Claude / OpenAI / Kimi',
              filled: true,
              fillColor: WhaleColors.surface,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: '选择预设',
                icon: const Icon(Icons.expand_more),
                onPressed: _pickProvider,
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _key,
            obscureText: true,
            decoration: InputDecoration(
              labelText: 'API Key',
              hintText: 'sk-…',
              filled: true,
              fillColor: WhaleColors.surface,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _url.isEmpty ? '接口地址：选择预设后自动填写' : '接口地址：$_url',
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
          ),
          const SizedBox(height: 18),
          Text(
            '只保存到本机。连接测试只调用「列模型」接口，不会产生费用；'
            '对话能力取决于该提供商是否支持 OpenAI 兼容地址。',
            style: TextStyle(
              fontSize: 11,
              color: WhaleColors.textGrey,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
