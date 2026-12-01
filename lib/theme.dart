import 'package:flutter/material.dart';

import 'design/tokens/colors.dart';

/// 主题模式：浅色 / 深色 / 跟随系统
enum WhaleThemeMode { light, dark, system }

/// 当前主题状态：颜色不再是常量，读这里决定取哪一套
///
/// 之前颜色写成 static const，散在二十多个文件里，想加深色只能全量重写；
/// 现在统一走 getter，切换主题时整应用跟着变。
class WhaleTheme {
  static final ValueNotifier<WhaleThemeMode> mode =
      ValueNotifier<WhaleThemeMode>(WhaleThemeMode.system);

  /// 由根组件按 MediaQuery 的实际亮度更新：system 模式由此决定
  static final ValueNotifier<bool> systemDark = ValueNotifier<bool>(false);

  static bool get isDark => switch (mode.value) {
    WhaleThemeMode.dark => true,
    WhaleThemeMode.light => false,
    WhaleThemeMode.system => systemDark.value,
  };

  /// 当前强调色：六套可选，标题、按钮、选中态统一跟它走
  static final ValueNotifier<WhaleAccent> accent = ValueNotifier<WhaleAccent>(
    whaleAccents.first,
  );
}

/// 一套强调色：浅色主题与深色主题各一套值
///
/// 浅色下用加深的主色（保证与浅底、白字的对比度），深色下用提亮的主色
/// （保证与深底的对比度）；两套都在 test/contrast_test.dart 里校验。
class WhaleAccent {
  final String id;
  final String name;
  final Color color;
  final Color deep;
  final Color dark;
  final Color darkDeep;

  const WhaleAccent(
    this.id,
    this.name,
    this.color,
    this.deep,
    this.dark,
    this.darkDeep,
  );
}

const List<WhaleAccent> whaleAccents = [
  WhaleAccent(
    'blue',
    '深海蓝',
    Color(0xFF2F49D1),
    Color(0xFF22379E),
    Color(0xFF7D93FF),
    Color(0xFF4D6BFE),
  ),
  WhaleAccent(
    'teal',
    '鲸青',
    Color(0xFF0A7A6F),
    Color(0xFF075F56),
    Color(0xFF2ED3C2),
    Color(0xFF12B5A5),
  ),
  WhaleAccent(
    'violet',
    '夜紫',
    Color(0xFF6D3FD6),
    Color(0xFF5530A8),
    Color(0xFFB49BFF),
    Color(0xFF8B5CF6),
  ),
  WhaleAccent(
    'amber',
    '琥珀',
    Color(0xFF8A5A00),
    Color(0xFF6C4600),
    Color(0xFFF5B84B),
    Color(0xFFD89A2A),
  ),
  WhaleAccent(
    'rose',
    '珊瑚',
    Color(0xFFB02862),
    Color(0xFF8E1F4F),
    Color(0xFFF584B8),
    Color(0xFFEC4899),
  ),
  WhaleAccent(
    'green',
    '海藻绿',
    Color(0xFF137A3C),
    Color(0xFF0E5C2D),
    Color(0xFF4ADE80),
    Color(0xFF22C55E),
  ),
];

WhaleAccent whaleAccentById(String id) {
  for (final a in whaleAccents) {
    if (a.id == id) return a;
  }
  return whaleAccents.first;
}

/// 鲸坞配色：浅色以 DeepSeek 蓝与白为主，深色用近黑底 + 冷灰字
class WhaleColors {
  static Color get blue => WhaleTheme.isDark
      ? WhaleTheme.accent.value.dark
      : WhaleTheme.accent.value.color;
  static Color get deepBlue => WhaleTheme.isDark
      ? WhaleTheme.accent.value.darkDeep
      : WhaleTheme.accent.value.deep;
  static Color get bg =>
      WhaleTheme.isDark ? AppPalette.darkBg : AppPalette.lightBg;
  static Color get surface =>
      WhaleTheme.isDark ? AppPalette.darkSurface : AppPalette.lightSurface;
  static Color get textGrey =>
      WhaleTheme.isDark ? AppPalette.darkTextSecondary : AppPalette.lightTextSecondary;
  static Color get textPrimary =>
      WhaleTheme.isDark ? AppPalette.darkText : AppPalette.lightText;
  static Color get divider =>
      WhaleTheme.isDark ? AppPalette.darkBorder : AppPalette.lightBorder;
  static Color get ok =>
      WhaleTheme.isDark ? AppPalette.okDark : AppPalette.okLight;
  static Color get warn =>
      WhaleTheme.isDark ? AppPalette.warnDark : AppPalette.warnLight;
  static Color get danger =>
      WhaleTheme.isDark ? AppPalette.dangerDark : AppPalette.dangerLight;
}

/// 页面切换动画：淡入叠加轻微位移
///
/// 使用统一的过渡效果替代各平台默认切换，时长沿用路由默认值（约 300 毫秒），
/// 既不会显得突兀，也不会拖慢操作
class FadeSlideTransitionsBuilder extends PageTransitionsBuilder {
  const FadeSlideTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 系统关闭动画时直接切换，遵守无障碍设置
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.02, 0.03),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// 页面转场：淡入叠加 4px 上浮，时长 240 毫秒
///
/// 比平台默认的缩放转场更轻，避免整页缩放带来的突兀感；位移幅度刻意压小，
/// 只用于暗示层级关系
class WhalePageTransitions extends PageTransitionsBuilder {
  const WhalePageTransitions();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) return child;
    // fade-through：旧页在 0–30% 淡出，新页在 20–100% 淡入，避免两页同时叠着
    final out = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(
        parent: secondaryAnimation,
        curve: const Interval(0, 0.3, curve: Curves.easeInCubic),
      ),
    );
    final inn = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: animation,
        curve: const Interval(0.2, 1, curve: Curves.easeOutCubic),
      ),
    );
    final scale = Tween<double>(begin: 0.985, end: 1).animate(
      CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
    );
    return FadeTransition(
      opacity: out,
      child: FadeTransition(
        opacity: inn,
        child: ScaleTransition(scale: scale, child: child),
      ),
    );
  }
}

/// 全局按压反馈：所有按钮按下时轻微缩小，松开弹回
///
/// 统一在主题层做，页面里不用逐处加；幅度很小（0.97），只给"按到了"的手感
class WhalePressScale extends StatefulWidget {
  final Widget child;
  const WhalePressScale({super.key, required this.child});

  @override
  State<WhalePressScale> createState() => _WhalePressScaleState();
}

class _WhalePressScaleState extends State<WhalePressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

ThemeData buildTheme([bool dark = false]) {
  final seed = dark
      ? ColorScheme.fromSeed(
          seedColor: WhaleColors.blue,
          brightness: Brightness.dark,
        )
      : ColorScheme.fromSeed(seedColor: WhaleColors.blue);
  // 面与文字全部取色板：此前 ThemeData 里另写一套深色值，和 WhaleColors 的
  // 页面/卡片不是同一个颜色，弹层与卡片一叠就看出来
  final bg = dark ? AppPalette.darkBg : AppPalette.lightBg;
  final surface = dark ? AppPalette.darkSurface : AppPalette.lightSurface;
  final surfaceHigh =
      dark ? AppPalette.darkSurfaceHigh : AppPalette.lightSurface;
  final onSurface = dark ? AppPalette.darkText : AppPalette.lightText;
  final onSurfaceVariant =
      dark ? AppPalette.darkTextSecondary : AppPalette.lightTextSecondary;
  final scheme = seed.copyWith(
    primary: dark ? WhaleTheme.accent.value.dark : WhaleTheme.accent.value.color,
    surface: surface,
    onSurface: onSurface,
    onSurfaceVariant: onSurfaceVariant,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: surfaceHigh,
    surfaceContainerHighest: surfaceHigh,
    outlineVariant: WhaleColors.divider,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    colorScheme: scheme,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: WhalePageTransitions(),
        TargetPlatform.iOS: WhalePageTransitions(),
      },
    ),
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    dividerColor: WhaleColors.divider,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? surfaceHigh : surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: WhaleColors.divider),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: WhaleColors.divider),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: WhaleColors.blue, width: 1.4),
      ),
      hintStyle: TextStyle(fontSize: 13, color: onSurface.withOpacity(0.45)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: onSurface),
      titleTextStyle: TextStyle(
        color: onSurface,
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
    ),
    cardTheme: CardTheme(color: surface, elevation: 0, margin: EdgeInsets.zero),
    popupMenuTheme: PopupMenuThemeData(
      color: surfaceHigh,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: WhaleColors.divider),
      ),
      textStyle: TextStyle(color: WhaleColors.textPrimary, fontSize: 13),
    ),
    dialogTheme: DialogTheme(
      backgroundColor: surfaceHigh,
      titleTextStyle: TextStyle(
        color: onSurface,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: TextStyle(color: onSurface, fontSize: 13, height: 1.5),
    ),
    textTheme:
        (dark
                ? Typography.material2021(
                    platform: TargetPlatform.android,
                    colorScheme: scheme,
                  ).white
                : Typography.material2021(
                    platform: TargetPlatform.android,
                    colorScheme: scheme,
                  ).black)
            .apply(bodyColor: onSurface, displayColor: onSurface),
    listTileTheme: ListTileThemeData(
      textColor: onSurface,
      iconColor: onSurfaceVariant,
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: surfaceHigh),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: dark ? const Color(0xFF2D323C) : const Color(0xFF2B3245),
      // 写死浅色文字：SnackBar 底永远是深色，不能跟着主题变
      contentTextStyle: TextStyle(color: Color(0xFFE8ECF4), fontSize: 13),
    ),
  );
}

/// 卡片统一装饰：一层表面 + 细边 + 极轻阴影，避免盒子套盒子
BoxDecoration whaleCardDecoration({double radius = 14}) => BoxDecoration(
  color: WhaleColors.surface,
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: WhaleColors.divider),
  boxShadow: [
    BoxShadow(
      color: Colors.black.withOpacity(WhaleTheme.isDark ? 0.18 : 0.03),
      blurRadius: 10,
      offset: const Offset(0, 3),
    ),
  ],
);
