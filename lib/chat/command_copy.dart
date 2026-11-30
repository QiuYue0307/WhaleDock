/// 内置斜杠命令执行结果的中文说法
///
/// 只做「整句完全匹配」；认不出的（插件命令、引擎新措辞）保留原文，
/// 不猜不改，避免把有效信息翻丢。
String? commandResultCopy(String? name, String? raw) {
  final text = raw?.trim();
  if (text == null || text.isEmpty) return null;
  switch (name) {
    case 'plan':
      return _plan[text];
    case 'goal':
      return _goal[text] ?? _goalPattern(text);
    case 'permission':
      return _permission(text);
    case 'compact':
      return _compact[text] ?? _compacted(text);
    case 'feedback':
      return _feedback[text] ?? _feedbackOk(text);
  }
  return null;
}

const _plan = <String, String>{
  'Plan mode on. Use /plan off to leave.': '已进入计划模式，输入 /plan off 退出',
  'Entering plan mode (applies from the next step). Use /plan off to leave.':
      '正在进入计划模式，从下一步开始生效；输入 /plan off 退出',
  'Plan mode off.': '已退出计划模式',
  'Leaving plan mode (applies from the next step).': '正在退出计划模式，从下一步开始生效',
  'Plan mode entry cancelled.': '已取消进入计划模式',
  'Plan mode is already inactive.': '当前不在计划模式',
  'Attachments cannot accompany /plan off.': '/plan off 不能带附件',
};

const _goal = <String, String>{
  'No goal to clear.': '当前没有目标',
  'Goal cleared.': '目标已清除',
  'Goal editing requires a replacement objective.': '修改目标需要新的目标描述',
  'The goal command is not valid for the current state.': '当前状态下不能执行这个目标命令',
};

String? _goalPattern(String text) {
  if (text.startsWith('A goal is already '))
    return '已有目标；要修改请用 /goal edit，或先 /goal clear';
  if (text.startsWith('No goal is currently set')) return '当前没有目标';
  final m = RegExp(
    r'^Goal(?: created| updated| paused| resumed)?\nStatus: (\w+)',
  ).firstMatch(text);
  if (m != null) {
    final status = switch (m.group(1)) {
      'active' => '进行中',
      'paused' => '已暂停',
      'blocked' => '被阻塞',
      _ => '已完成',
    };
    return '目标状态：$status';
  }
  return null;
}

String? _permission(String text) {
  final m = RegExp(r'^preset ([\w.-]+)$').firstMatch(text);
  if (m != null) return '权限档位已切换为 ${m.group(1)}';
  if (text.startsWith('current preset ')) return '当前权限档位：$text';
  if (text.startsWith('unknown preset ')) return '没有这个权限档位';
  return null;
}

const _compact = <String, String>{
  'No compactable history yet.': '还没有可以压缩的历史',
  'Compaction cancelled.': '已取消压缩',
  'Compaction is unavailable because this process has an active compaction, or the agent is not idle.':
      '当前不能压缩：已有压缩在进行，或助手还没空闲',
  'Compaction finished, but the session could not be saved.': '压缩完成，但会话保存失败',
  'Usage: /compact (no arguments)': '用法：/compact（不带参数）',
  'Compaction could not produce a useful summary.': '压缩没能生成有用的摘要',
};

String? _compacted(String text) {
  final m = RegExp(
    r'^Compacted (\d+) history items \(~(\d+) tokens\)\.$',
  ).firstMatch(text);
  if (m == null) return null;
  return '已压缩 ${m.group(1)} 条历史（约 ${m.group(2)} tokens）';
}

const _feedback = <String, String>{
  'Feedback text is required. Usage: /feedback <text>':
      '反馈内容不能为空，用法：/feedback <内容>',
};

String? _feedbackOk(String text) {
  if (RegExp(
    r'^Feedback recorded for session [^\n]+\nAnonymous user:',
  ).hasMatch(text)) {
    return '反馈已提交';
  }
  return null;
}
