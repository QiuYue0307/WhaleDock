import 'package:flutter/foundation.dart';

/// 会话标题的唯一来源
///
/// 侧栏、会话列表、对话页都读这一份；引擎推来的标题、用户重命名的结果
/// 都写到这里，避免两处显示不一致。
class SessionTitles extends ChangeNotifier {
  SessionTitles._();

  static final SessionTitles instance = SessionTitles._();

  final Map<String, String> _titles = {};

  String? titleOf(String id) {
    final t = _titles[id];
    return (t == null || t.isEmpty) ? null : t;
  }

  void set(String id, String title) {
    final t = title.trim();
    if (id.isEmpty || t.isEmpty) return;
    if (_titles[id] == t) return;
    _titles[id] = t;
    notifyListeners();
  }

  /// 删除会话后清掉本地标题缓存
  void remove(String id) {
    if (_titles.remove(id) != null) notifyListeners();
  }

  /// 引擎只返回空标题时不要覆盖已有标题
  void keep(String id, String title) => set(id, title);
}
