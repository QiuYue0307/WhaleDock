import 'package:shared_preferences/shared_preferences.dart';

/// 轻量设置存储：镜像、协议端与 API Key
class Store {
  static SharedPreferences? _p;

  static Future<SharedPreferences> _prefs() async {
    _p ??= await SharedPreferences.getInstance();
    return _p!;
  }

  static Future<String> ghProxy() async => (await _prefs()).getString('gh_proxy') ?? '';

  /// npm 下载源（用于安装 DSH 依赖）
  static Future<String> npmRegistry() async =>
      (await _prefs()).getString('npm_registry') ?? '';
  static Future<void> setNpmRegistry(String v) async =>
      (await _prefs()).setString('npm_registry', v);
  static Future<void> setGhProxy(String v) async =>
      (await _prefs()).setString('gh_proxy', v);

  static Future<String> engine() async =>
      (await _prefs()).getString('qq_engine') ?? 'lagrange';
  static Future<void> setEngine(String v) async =>
      (await _prefs()).setString('qq_engine', v);

  /// 工作台缩放比例（1.0 = 原始大小），默认 0.75
  static Future<double> workbenchZoom() async {
    final v = (await _prefs()).getDouble('wb_zoom');
    if (v == null) return 0.75;
    return v.clamp(0.5, 1.5);
  }

  static Future<void> setWorkbenchZoom(double v) async =>
      (await _prefs()).setDouble('wb_zoom', v.clamp(0.5, 1.5));

  /// 全屏方向：auto / portrait / landscape
  /// 主题：light / dark / system
  static Future<String> themeMode() async =>
      (await _prefs()).getString('theme_mode') ?? 'system';

  static Future<void> setThemeMode(String v) async =>
      (await _prefs()).setString('theme_mode', v);

  static Future<String> workbenchOrientation() async =>
      (await _prefs()).getString('wb_orient') ?? 'auto';

  static Future<void> setWorkbenchOrientation(String v) async =>
      (await _prefs()).setString('wb_orient', v);

  /// 引擎默认端口：start.sh 读取 .whaledock/port，被占用时自动顺延
  static Future<int> defaultPort() async {
    final v = (await _prefs()).getInt('default_port');
    return (v == null || v < 1024 || v > 65535) ? 3081 : v;
  }

  static Future<void> setDefaultPort(int v) async =>
      (await _prefs()).setInt('default_port', v.clamp(1024, 65535));

  /// 余额缓存：进页面先用缓存值渲染（第一帧就是上次的数），再后台刷新，
  /// 数字从旧值滚动到新值
  static Future<void> cacheBalance(String total, String currency) async {
    final p = await _prefs();
    await p.setString('balance_total', total);
    await p.setString('balance_currency', currency);
    await p.setInt('balance_at',
        DateTime.now().millisecondsSinceEpoch);
  }

  static Future<({String total, String currency, DateTime at})?>
      cachedBalance() async {
    final p = await _prefs();
    final total = p.getString('balance_total');
    if (total == null) return null;
    final currency = p.getString('balance_currency') ?? 'CNY';
    final at = p.getInt('balance_at') ?? 0;
    return (
      total: total,
      currency: currency,
      at: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }

  /// 网络代理（http://127.0.0.1:7890 这类本地代理；空 = 直连，跟随系统 VPN）
  static Future<String> proxy() async =>
      (await _prefs()).getString('net_proxy') ?? '';
  static Future<void> setProxy(String v) async =>
      (await _prefs()).setString('net_proxy', v);

  static Future<String> apiKey() async =>
      (await _prefs()).getString('deepseek_api_key') ?? '';
  static Future<void> setApiKey(String v) async =>
      (await _prefs()).setString('deepseek_api_key', v);

  /// 运行环境是否已搭建
  ///
  /// 这是启动时唯一的状态判据：界面只读它决定弹不弹确认、卡片显不显示，
  /// 不再现算环境，避免异步检测的竞态（卡片晚出现、弹窗叠加都源于此）。
  /// 只有搭建流程跑完且自检通过才写入 true，所以它一旦为真就代表环境真能跑
  /// 资源页上次选的分类与排序：退出再进还停在原处
  static Future<String> marketCategory() async =>
      (await _prefs()).getString('market_cat_slug') ?? '';

  static Future<String> marketCategoryKey() async =>
      (await _prefs()).getString('market_cat_key') ?? '';

  static Future<String> marketSort() async =>
      (await _prefs()).getString('market_sort') ?? 'stars';

  static Future<void> setMarketPick(
      String slug, String key, String sort) async {
    final p = await _prefs();
    await p.setString('market_cat_slug', slug);
    await p.setString('market_cat_key', key);
    await p.setString('market_sort', sort);
  }

  static Future<bool> runtimeBuilt() async =>
      (await _prefs()).getBool('runtime_built') ?? false;
  static Future<void> setRuntimeBuilt(bool v) async =>
      (await _prefs()).setBool('runtime_built', v);
}
