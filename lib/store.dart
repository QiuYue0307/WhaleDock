import 'package:shared_preferences/shared_preferences.dart';

/// 轻量设置存储：镜像、协议端与 API Key
class Store {
  static SharedPreferences? _p;

  static Future<SharedPreferences> _prefs() async {
    _p ??= await SharedPreferences.getInstance();
    return _p!;
  }

  static Future<String> ghProxy() async =>
      (await _prefs()).getString('gh_proxy') ?? '';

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
    await p.setInt('balance_at', DateTime.now().millisecondsSinceEpoch);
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
    String slug,
    String key,
    String sort,
  ) async {
    final p = await _prefs();
    await p.setString('market_cat_slug', slug);
    await p.setString('market_cat_key', key);
    await p.setString('market_sort', sort);
  }

  static Future<bool> runtimeBuilt() async =>
      (await _prefs()).getBool('runtime_built') ?? false;
  static Future<void> setRuntimeBuilt(bool v) async =>
      (await _prefs()).setBool('runtime_built', v);

  /// 新手引导是否已看过：只看一次，之后可在选项页重看
  static Future<bool> onboarded() async =>
      (await _prefs()).getBool('onboarded') ?? false;
  static Future<void> setOnboarded(bool v) async =>
      (await _prefs()).setBool('onboarded', v);

  /// 打开应用后是否自动启动 DSH：默认关，与 dsh-go 对齐（不在开机/启动时自动拉引擎）。
  /// 开关在「引擎参数」页；引擎仍会在进入对话页时按需启动。
  static Future<bool> autoStart() async =>
      (await _prefs()).getBool('auto_start') ?? false;
  static Future<void> setAutoStart(bool v) async =>
      (await _prefs()).setBool('auto_start', v);

  /// 宠物：显示开关、大小（逻辑像素）、安静模式
  static Future<bool> petEnabled() async =>
      (await _prefs()).getBool('pet_enabled') ?? true;
  static Future<void> setPetEnabled(bool v) async =>
      (await _prefs()).setBool('pet_enabled', v);

  static Future<double> petSize() async {
    final v = (await _prefs()).getDouble('pet_size');
    return (v ?? 72).clamp(56, 120).toDouble();
  }

  static Future<void> setPetSize(double v) async =>
      (await _prefs()).setDouble('pet_size', v.clamp(56, 120).toDouble());

  static Future<bool> petQuiet() async =>
      (await _prefs()).getBool('pet_quiet') ?? false;
  static Future<void> setPetQuiet(bool v) async =>
      (await _prefs()).setBool('pet_quiet', v);

  /// 是否允许引擎调用手机操控（桥与工具插件）
  static Future<bool> phoneBridge() async =>
      (await _prefs()).getBool('phone_bridge') ?? false;
  static Future<void> setPhoneBridge(bool v) async =>
      (await _prefs()).setBool('phone_bridge', v);

  /// 宠物是否在应用外显示（桌面悬浮）
  static Future<bool> petOverlay() async =>
      (await _prefs()).getBool('pet_overlay') ?? false;
  static Future<void> setPetOverlay(bool v) async =>
      (await _prefs()).setBool('pet_overlay', v);

  /// 应用在后台时，回复完成是否发系统通知
  static Future<bool> notifyReply() async =>
      (await _prefs()).getBool('notify_reply') ?? true;
  static Future<void> setNotifyReply(bool v) async =>
      (await _prefs()).setBool('notify_reply', v);

  /// 最近打开的会话：后台任务等页面按它取上下文
  static Future<String> lastSessionId() async =>
      (await _prefs()).getString('last_session_id') ?? '';
  static Future<void> setLastSessionId(String id) async {
    final p = await _prefs();
    if (id.isEmpty) {
      await p.remove('last_session_id');
    } else {
      await p.setString('last_session_id', id);
    }
  }

  /// 自动启动失败次数：连续失败两次就停手，等用户手动启动
  static Future<int> autoStartFails() async =>
      (await _prefs()).getInt('auto_start_fails') ?? 0;
  static Future<void> setAutoStartFails(int v) async =>
      (await _prefs()).setInt('auto_start_fails', v.clamp(0, 99));

  /// 挂件松手后是否吸附到屏幕边缘（默认开）
  static Future<bool> petSnap() async =>
      (await _prefs()).getBool('pet_snap') ?? true;
  static Future<void> setPetSnap(bool v) async =>
      (await _prefs()).setBool('pet_snap', v);

  /// 键盘弹出时挂件是否上移（默认开）
  static Future<bool> petAvoidKeyboard() async =>
      (await _prefs()).getBool('pet_avoid_kb') ?? true;
  static Future<void> setPetAvoidKeyboard(bool v) async =>
      (await _prefs()).setBool('pet_avoid_kb', v);

  /// 挂件位置（0 到 1 的比例，避免不同屏幕尺寸下越界）
  static Future<({double x, double y})?> petPosition() async {
    final p = await _prefs();
    final x = p.getDouble('pet_x');
    final y = p.getDouble('pet_y');
    if (x == null || y == null) return null;
    return (x: x, y: y);
  }

  static Future<void> setPetPosition(double x, double y) async {
    final p = await _prefs();
    await p.setDouble('pet_x', x.clamp(0.0, 1.0));
    await p.setDouble('pet_y', y.clamp(0.0, 1.0));
  }

  /// 鲸鲸对用户的称呼
  static Future<String> userAlias() async =>
      (await _prefs()).getString('user_alias') ?? '老大';
  static Future<void> setUserAlias(String v) async =>
      (await _prefs()).setString('user_alias', v.trim().isEmpty ? '老大' : v.trim());

  /// 强调色 id（见 theme.dart 的 whaleAccents）
  static Future<String> themeAccent() async =>
      (await _prefs()).getString('theme_accent') ?? 'blue';
  static Future<void> setThemeAccent(String id) async =>
      (await _prefs()).setString('theme_accent', id);

  /// 横屏优先：默认锁定横屏（左右都行），真机想在竖屏用时可在设置里关掉
  /// 屏幕方向：auto=跟随系统，portrait=竖屏，landscape=横屏
  static Future<String> screenOrientation() async {
    final p = await _prefs();
    final v = p.getString('screen_orientation');
    if (v != null && v.isNotEmpty) return v;
    // 兼容旧版「横屏优先」开关：默认竖屏
    final old = p.getBool('landscape_only');
    return old == true ? 'landscape' : 'portrait';
  }

  static Future<void> setScreenOrientation(String v) async =>
      (await _prefs()).setString('screen_orientation', v);

  static Future<bool> landscapeOnly() async =>
      (await screenOrientation()) == 'landscape';
  static Future<void> setLandscapeOnly(bool v) async =>
      setScreenOrientation(v ? 'landscape' : 'portrait');

  /// QQ 接入：remote = 连远程 OneBot（NapCat/LLBot 等）；local = 本机协议端（后续支持）
  static Future<String> qqMode() async =>
      (await _prefs()).getString('qq_mode') ?? 'remote';
  static Future<void> setQqMode(String v) async =>
      (await _prefs()).setString('qq_mode', v);

  static Future<String> qqWs() async =>
      (await _prefs()).getString('qq_ws') ?? '';
  static Future<void> setQqWs(String v) async =>
      (await _prefs()).setString('qq_ws', v.trim());

  static Future<String> qqToken() async =>
      (await _prefs()).getString('qq_token') ?? '';
  static Future<void> setQqToken(String v) async =>
      (await _prefs()).setString('qq_token', v);

  /// 语音朗读：开关与语速（0.2~1.0，默认 0.5）
  static Future<bool> ttsEnabled() async =>
      (await _prefs()).getBool('tts_enabled') ?? false;
  static Future<void> setTtsEnabled(bool v) async =>
      (await _prefs()).setBool('tts_enabled', v);

  static Future<double> ttsRate() async {
    final v = (await _prefs()).getDouble('tts_rate');
    return (v ?? 0.5).clamp(0.2, 1.0).toDouble();
  }

  static Future<void> setTtsRate(double v) async =>
      (await _prefs()).setDouble('tts_rate', v.clamp(0.2, 1.0).toDouble());

  /// 会话的本地状态：置顶 / 归档 / 隐藏（引擎没有对应接口）
  static Future<Set<String>> _sessionIdSet(String key) async {
    final l = (await _prefs()).getStringList(key) ?? const <String>[];
    return l.toSet();
  }

  static Future<void> _setSessionIdSet(String key, Set<String> ids) async =>
      (await _prefs()).setStringList(key, ids.toList());

  static Future<Set<String>> pinnedSessions() => _sessionIdSet('pinned_sessions');
  static Future<void> setPinnedSessions(Set<String> ids) =>
      _setSessionIdSet('pinned_sessions', ids);

  static Future<Set<String>> archivedSessions() =>
      _sessionIdSet('archived_sessions');
  static Future<void> setArchivedSessions(Set<String> ids) =>
      _setSessionIdSet('archived_sessions', ids);

  static Future<Set<String>> hiddenSessions() => _sessionIdSet('hidden_sessions');
  static Future<void> setHiddenSessions(Set<String> ids) =>
      _setSessionIdSet('hidden_sessions', ids);
}
