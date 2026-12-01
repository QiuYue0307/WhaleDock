import 'package:flutter/material.dart';

/// 应用路由表：页面构造集中在这里，壳层与抽屉只引用语义名字
///
/// 迁移期先用 Navigator 封装，不引入 go_router；等页面收敛后再换实现。
abstract final class AppRoutes {
  static Future<T?> push<T>(BuildContext context, WidgetBuilder builder) {
    return Navigator.of(context).push<T>(
      MaterialPageRoute<T>(builder: builder),
    );
  }
}
