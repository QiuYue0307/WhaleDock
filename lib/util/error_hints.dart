/// 错误特征 → 人话：界面只翻译首因，完整日志留给复制/导出
///
/// 原则：只给一句能指导下一步动作的话，不逐行翻译；匹配不到就不显示
String humanHint(String log) {
  final l = log.toLowerCase();
  if (l.isEmpty) return '';
  if (l.contains('eacces') && l.contains('link')) {
    return '会话文件被系统拒绝（硬链接限制）：请在「运行环境」里更新到最新版本后重试';
  }
  if (l.contains('no space left')) {
    return '存储空间不足：到「存储」页清理后重试';
  }
  if (l.contains('could not resolve') ||
      l.contains('name or service not known') ||
      l.contains('connection timed out') ||
      l.contains('timed out') ||
      l.contains('connection refused')) {
    return '网络不通：检查 VPN / 分应用代理，或在「设置 → 网络」里填代理地址';
  }
  if (l.contains('oauth') || l.contains('401') || l.contains('invalid api key')) {
    return 'API Key 无效或已过期：到「选项 → 账户」重新填写';
  }
  if (l.contains('429') || l.contains('rate limit')) {
    return '请求太频繁（限流）：稍等再试';
  }
  if (l.contains('killed') || l.contains('out of memory') || l.contains('oom')) {
    return '内存不足被系统结束：关闭其他应用，或换更小的模型';
  }
  if (l.contains('permission denied')) {
    return '权限不足：多为运行环境不完整，可重新更新运行环境';
  }
  if (l.contains('ssl') || l.contains('certificate')) {
    return '证书校验失败：检查系统时间与代理设置';
  }
  return '';
}
