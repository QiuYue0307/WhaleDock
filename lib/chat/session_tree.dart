import 'dart:async';

import 'package:flutter/foundation.dart';

import '../service/manager.dart';
import 'dsh_connection.dart';
import 'session_titles.dart';

/// 侧栏会话树里的一条
class SessionNode {
  final String id;
  final String title;
  final DateTime? at;
  final bool running;

  const SessionNode({
    required this.id,
    required this.title,
    this.at,
    this.running = false,
  });
}

/// 侧栏的会话树数据源
///
/// 只列根会话（子代理会话挂在各自上级下面，由对话页里的胶囊展示）。
/// 引擎没起来时不报错卡住，只给一句「引擎未运行」——侧栏不该因此打不开。
class SessionTreeController extends ChangeNotifier {
  final List<SessionNode> sessions = [];
  bool loading = false;
  String hint = '';

  DshConnection? _conn;
  bool _disposed = false;

  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    _notify();
    try {
      final url = ServiceManager.instance.urlOf('dsh');
      if (url.isEmpty) {
        hint = '引擎未运行';
        sessions.clear();
        return;
      }
      final conn = _conn ??= await DshConnection.open(url);
      final r = await conn.call('session/list', {
        '_request': <String, dynamic>{},
      });
      final items = (r['items'] as List?) ?? const [];
      final out = <SessionNode>[];
      for (final it in items) {
        if (it is! Map) continue;
        final id = it['sessionId']?.toString() ?? '';
        if (id.isEmpty) continue;
        // 子代理会话不进侧栏：它们在对话页的胶囊里，避免树太深
        if ((it['parentSessionId']?.toString() ?? '').isNotEmpty) continue;
        final at = (it['updatedAt'] as num?)?.toInt() ?? 0;
        final rawTitle = it['title']?.toString() ?? '';
        if (rawTitle.isNotEmpty) SessionTitles.instance.set(id, rawTitle);
        out.add(
          SessionNode(
            id: id,
            title:
                SessionTitles.instance.titleOf(id) ??
                (rawTitle.isEmpty ? '新对话' : rawTitle),
            at: at > 0 ? DateTime.fromMillisecondsSinceEpoch(at) : null,
            running: it['running'] == true,
          ),
        );
      }
      out.sort((a, b) {
        final x = a.at?.millisecondsSinceEpoch ?? 0;
        final y = b.at?.millisecondsSinceEpoch ?? 0;
        return y.compareTo(x);
      });
      sessions
        ..clear()
        ..addAll(out);
      hint = out.isEmpty ? '还没有对话' : '';
    } catch (e) {
      hint = '无法读取会话：$e';
    } finally {
      loading = false;
      _notify();
    }
  }

  /// 会话可能在别的设备上被删/新建：连接失效时让下次重连
  void resetConnection() {
    _conn?.close();
    _conn = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _conn?.close();
    super.dispose();
  }
}
