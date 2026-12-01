import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

import 'runtime_env.dart';

/// 一个终端会话：pty + 终端缓冲 + 滚动位置都留在这里
///
/// 会话由中枢持有，不由页面持有：返回键不该杀掉 shell，重新进来还应该在原目录。
class TerminalSession {
  TerminalSession(this.id, this.title);

  final int id;
  String title;
  final Terminal terminal = Terminal(maxLines: 8000);
  Pty? pty;
  StreamSubscription? outSub;
  Future<void>? attaching;
  bool get alive => pty != null;
}

class TerminalSessions {
  TerminalSessions._();
  static final TerminalSessions instance = TerminalSessions._();

  final List<TerminalSession> sessions = <TerminalSession>[];
  final ValueNotifier<int> active = ValueNotifier<int>(0);
  int _seq = 0;

  /// 终端外观：字号与四色（背景/文字/光标/强调）
  static const defaultFont = 13.0;
  final ValueNotifier<double> fontSize = ValueNotifier<double>(defaultFont);
  final ValueNotifier<int> background = ValueNotifier<int>(0xFF000000);
  final ValueNotifier<int> foreground = ValueNotifier<int>(0xFFE8E8E8);
  final ValueNotifier<int> cursorColor = ValueNotifier<int>(0xFFD0D0D0);
  final ValueNotifier<int> accent = ValueNotifier<int>(0xFF4CAF50);

  bool _loaded = false;

  Future<void> loadPrefs() async {
    if (_loaded) return;
    _loaded = true;
    final p = await SharedPreferences.getInstance();
    fontSize.value = p.getDouble('term_font') ?? defaultFont;
    background.value = p.getInt('term_bg') ?? 0xFF000000;
    foreground.value = p.getInt('term_fg') ?? 0xFFE8E8E8;
    cursorColor.value = p.getInt('term_cursor') ?? 0xFFD0D0D0;
    accent.value = p.getInt('term_accent') ?? 0xFF4CAF50;
  }

  Future<void> savePrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble('term_font', fontSize.value);
    await p.setInt('term_bg', background.value);
    await p.setInt('term_fg', foreground.value);
    await p.setInt('term_cursor', cursorColor.value);
    await p.setInt('term_accent', accent.value);
  }

  TerminalSession get current {
    if (sessions.isEmpty) {
      return _spawn();
    }
    active.value = active.value.clamp(0, sessions.length - 1);
    return sessions[active.value];
  }

  TerminalSession _spawn() {
    final s = TerminalSession(++_seq, '终端');
    sessions.add(s);
    active.value = sessions.length - 1;
    return s;
  }

  /// 新开会话（不改变已有会话的状态）
  Future<TerminalSession> newSession() async {
    final s = _spawn();
    await attach(s);
    return s;
  }

  /// 在 await 之前占位，保证并发调用都 join 到同一次 attach，
  /// 否则会起两个 Pty（两个 bash 抢同一个终端，第一个失去引用永不 kill）
  Future<void> attach(TerminalSession s) {
    final existing = s.attaching;
    if (existing != null) return existing;
    late final Future<void> f;
    f = _doAttach(s).whenComplete(() {
      if (identical(s.attaching, f)) s.attaching = null;
    });
    s.attaching = f;
    return f;
  }

  Future<void> _doAttach(TerminalSession s) async {
    if (s.pty != null) return;
    late String exe;
    late Map<String, String> env;
    final envReady = await RuntimeEnv.instance.ready();
    if (envReady) {
      final prefix = await RuntimeEnv.instance.prefixPath();
      final home = await RuntimeEnv.instance.homePath();
      exe = '$prefix/bin/bash';
      env = {
        ...await RuntimeEnv.instance.execEnv(),
        'HOME': home,
        'PREFIX': prefix,
        'TERM': 'xterm-256color',
        'LANG': 'en_US.UTF-8',
        'PS1': r'\[\e[32m\]\w\[\e[0m\] \$ ',
      };
    } else {
      exe = '/system/bin/sh';
      env = {'TERM': 'xterm-256color', 'HOME': '/data/local/tmp'};
    }
    // bash 是 Termux 包，编译时把 system bashrc 指到 com.termux 路径；
    // 应用前缀里没有那个路径，会报 Permission denied。跳过系统 rc，
    // 需要时由用户在自己的 shell 里 source。
    final pty = Pty.start(
      exe,
      arguments: const ['--noprofile', '--norc', '-i'],
      environment: env,
    );
    s.pty = pty;
    s.terminal.write('\x1b[2J\x1b[H');
    s.outSub = pty.output.listen((data) {
      s.terminal.write(utf8.decode(data, allowMalformed: true));
    }, onDone: () {
      // shell 自己 exit / 被 OOM：会话已死，页面据此撤掉标签
      s.pty = null;
    });
    s.terminal.onOutput = (data) {
      pty.write(const Utf8Encoder().convert(data));
    };
    s.terminal.onResize = (w, h, pw, ph) {
      pty.resize(h, w);
    };
  }

  void _teardown(TerminalSession s) {
    // 顺序：先解绑回调（避免 kill 后还有数据写进已死 pty）→ 取消订阅 → 再 kill
    s.terminal.onOutput = null;
    s.terminal.onResize = null;
    s.outSub?.cancel();
    s.outSub = null;
    s.pty?.kill();
    s.pty = null;
    s.attaching = null;
  }

  void close(TerminalSession s) {
    _teardown(s);
    sessions.remove(s);
    if (sessions.isEmpty) {
      active.value = 0;
    } else {
      active.value = active.value.clamp(0, sessions.length - 1);
    }
  }

  void closeAll() {
    for (final s in List<TerminalSession>.from(sessions)) {
      _teardown(s);
    }
    sessions.clear();
    active.value = 0;
  }
}
