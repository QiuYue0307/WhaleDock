/// 错误分类：让界面能用一句话说清「哪一类问题、下一步做什么」
enum ChatErrorKind { network, auth, engine, protocol, unknown }

ChatErrorKind classifyChatError(String raw) {
  final t = raw.toLowerCase();
  if (t.contains('401') ||
      t.contains('403') ||
      t.contains('unauthorized') ||
      t.contains('token') ||
      t.contains('credential') ||
      t.contains('api key')) {
    return ChatErrorKind.auth;
  }
  if (t.contains('socket') ||
      t.contains('websocket') ||
      t.contains('connection') ||
      t.contains('timeout') ||
      t.contains('network') ||
      t.contains('host')) {
    return ChatErrorKind.network;
  }
  if (t.contains('engine') ||
      t.contains('引擎') ||
      t.contains('未运行') ||
      t.contains('not running')) {
    return ChatErrorKind.engine;
  }
  if (t.contains('protocol') ||
      t.contains('invalid') ||
      t.contains('unexpected') ||
      t.contains('parse')) {
    return ChatErrorKind.protocol;
  }
  return ChatErrorKind.unknown;
}

extension ChatErrorCopy on ChatErrorKind {
  String get title => switch (this) {
    ChatErrorKind.network => '连接中断',
    ChatErrorKind.auth => '凭证不可用',
    ChatErrorKind.engine => '引擎未就绪',
    ChatErrorKind.protocol => '协议不匹配',
    ChatErrorKind.unknown => '出错了',
  };

  String get hint => switch (this) {
    ChatErrorKind.network => '检查网络或引擎状态，稍后重试',
    ChatErrorKind.auth => '到设置里检查 API Key',
    ChatErrorKind.engine => '在对话页点「启动引擎」，或稍候自动重连',
    ChatErrorKind.protocol => '引擎版本可能与本应用不匹配',
    ChatErrorKind.unknown => '可到日志页查看详细输出',
  };
}
