import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../container/terminal_sessions.dart';
import '../theme.dart';

/// 交互式终端：真实 pty + Termux 观感
///
/// 与 Termux 对齐的几件事：返回不杀会话、可新开/切换会话、两排功能键
/// （CTRL/ALT 是粘滞修饰键，不是发字符）、长按出扩展键、字号与配色可调、
/// 长按可复制、可粘贴。没有 AppBar 与悬浮按钮：终端就该只剩终端。
class PtyTerminalPage extends StatefulWidget {
  final VoidCallback onBack;
  const PtyTerminalPage({super.key, required this.onBack});

  @override
  State<PtyTerminalPage> createState() => _PtyTerminalPageState();
}

class _PtyTerminalPageState extends State<PtyTerminalPage> {
  final _hub = TerminalSessions.instance;
  final _focus = FocusNode();
  TerminalController? _controller;
  TerminalSession? _session;

  bool _ctrl = false;
  bool _alt = false;

  @override
  void initState() {
    super.initState();
    _openCurrent();
    _hub.active.addListener(_onSwitch);
  }

  Future<void> _openCurrent() async {
    await _hub.loadPrefs();
    final s = _hub.current;
    _session = s;
    _controller = TerminalController();
    await _hub.attach(s);
    if (mounted) setState(() {});
  }

  void _onSwitch() {
    final n = _hub.sessions.isEmpty ? null : _hub.current;
    if (n == null || !mounted) return;
    setState(() {
      _session = n;
      _controller = TerminalController();
    });
    _hub.attach(n);
  }

  @override
  void dispose() {
    _hub.active.removeListener(_onSwitch);
    // 只释放页面自己的焦点，pty 留在中枢里：返回不杀会话
    _focus.dispose();
    super.dispose();
  }

  /// 粘滞修饰键：点一下点亮，下一个键生效后自动取消
  void _send(String seq) {
    final t = _session?.terminal;
    if (t == null) return;
    var out = seq;
    if (_ctrl && seq.length == 1) {
      final c = seq.codeUnitAt(0);
      if (c >= 0x40 && c <= 0x7F) out = String.fromCharCode(c & 0x1F);
      _ctrl = false;
    } else if (_alt && seq.length == 1) {
      out = '\x1b$seq';
      _alt = false;
    }
    t.onOutput?.call(out);
    setState(() {});
    _focus.requestFocus();
  }

  void _toggleMod(String which) {
    setState(() {
      if (which == 'ctrl') {
        _ctrl = !_ctrl;
        if (_ctrl) _alt = false;
      } else {
        _alt = !_alt;
        if (_alt) _ctrl = false;
      }
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    _session?.terminal.onOutput?.call(text);
  }

  void _copySelection() {
    final t = _session?.terminal;
    if (t == null) return;
    // xterm 的选区 API 各版本略有出入，这里用动态调用 + 兜底，
    // 拿不到选区就当没点过，不让一次复制把整页拖垮
    try {
      final dynamic sel = (t as dynamic).selection;
      if (sel == null) return;
      final dynamic buffer = (t as dynamic).buffer;
      final String text = buffer.getText(sel) as String;
      if (text.isEmpty) return;
      Clipboard.setData(ClipboardData(text: text));
    } catch (_) {}
  }

  /// 长按扩展键：F1–F12、Home/End/PgUp/PgDn、Ctrl 组合
  Future<void> _extraKeys() async {
    const items = <String, String>{
      'Home': '\x1b[H',
      'End': '\x1b[F',
      'PgUp': '\x1b[5~',
      'PgDn': '\x1b[6~',
      'Ctrl+C': '\x03',
      'Ctrl+D': '\x04',
      'Ctrl+L': '\x0c',
      'Ctrl+Z': '\x1a',
      'F1': '\x1bOP',
      'F2': '\x1bOQ',
      'F3': '\x1bOR',
      'F4': '\x1bOS',
      'F5': '\x1b[15~',
      'F6': '\x1b[17~',
    };
    final pick = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF161616),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in items.entries)
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(e.value),
                  style: TextButton.styleFrom(
                    backgroundColor: const Color(0xFF202020),
                    foregroundColor: const Color(0xFFD0D0D0),
                    minimumSize: const Size(64, 38),
                  ),
                  child: Text(e.key,
                      style: const TextStyle(
                          fontSize: 12, fontFamily: 'monospace')),
                ),
            ],
          ),
        ),
      ),
    );
    if (pick != null) _send(pick);
  }

  /// 字号与配色：一个面板，四色 + 字号，几十个常用色可选
  Future<void> _appearance() async {
    const palette = <int>[
      0xFF000000, 0xFF0F172A, 0xFF1C1C1C, 0xFF161616, 0xFF002B36,
      0xFF282C34, 0xFF2E3440, 0xFF3B4252, 0xFF444444, 0xFF5C6370,
      0xFF7F7F7F, 0xFF9E9E9E, 0xFFB0B0B0, 0xFFD0D0D0, 0xFFE8E8E8,
      0xFFFFFFFF, 0xFFD9534F, 0xFFFF6B6B, 0xFFE06C75, 0xFFFF8C42,
      0xFFD8A657, 0xFFF0C674, 0xFFE5C07B, 0xFFF4D03F, 0xFFFFD866,
      0xFF4CAF50, 0xFF7EE787, 0xFF98C379, 0xFFA3BE8C, 0xFF56B6C2,
      0xFF89DDFF, 0xFF5B8DEF, 0xFF82AAFF, 0xFF61AFEF, 0xFFB07CC6,
      0xFFD2A8FF, 0xFFC678DD, 0xFFE06C9F, 0xFFFF7EB6, 0xFFA9BEF0,
    ];
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: WhaleColors.surface,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          Widget swatch(int color, ValueNotifier<int> target) => InkWell(
                onTap: () {
                  target.value = color;
                  setSheet(() {});
                  setState(() {});
                },
                child: Container(
                  width: 26,
                  height: 26,
                  margin: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Color(color),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                        color: target.value == color
                            ? const Color(0xFF5B8DEF)
                            : const Color(0xFFE2E8F0),
                        width: target.value == color ? 2 : 1),
                  ),
                ),
              );
          Widget block(String label, ValueNotifier<int> target) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Wrap(
                    children: [
                      for (final c in palette) swatch(c, target),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
              );
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('字号',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)),
                      Expanded(
                        child: Slider(
                          value: _hub.fontSize.value,
                          min: 8,
                          max: 24,
                          divisions: 16,
                          label: _hub.fontSize.value.round().toString(),
                          onChanged: (v) {
                            _hub.fontSize.value = v;
                            setSheet(() {});
                            setState(() {});
                          },
                        ),
                      ),
                      Text('${_hub.fontSize.value.round()}pt',
                          style: const TextStyle(fontSize: 11)),
                    ],
                  ),
                  block('背景', _hub.background),
                  block('文字', _hub.foreground),
                  block('光标', _hub.cursorColor),
                  block('提示符强调', _hub.accent),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        await _hub.savePrefs();
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                      child: const Text('完成'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  TerminalTheme _theme() => TerminalTheme(
        cursor: Color(_hub.cursorColor.value),
        selection: const Color(0x663B82F6),
        foreground: Color(_hub.foreground.value),
        background: Color(_hub.background.value),
        black: const Color(0xFF1C1C1C),
        red: const Color(0xFFD9534F),
        green: Color(_hub.accent.value),
        yellow: const Color(0xFFD8A657),
        blue: const Color(0xFF5B8DEF),
        magenta: const Color(0xFFB07CC6),
        cyan: const Color(0xFF56B6C2),
        white: const Color(0xFFE8E8E8),
        brightBlack: const Color(0xFF5C6370),
        brightRed: const Color(0xFFFF6B6B),
        brightGreen: const Color(0xFF7EE787),
        brightYellow: const Color(0xFFF0C674),
        brightBlue: const Color(0xFF82AAFF),
        brightMagenta: const Color(0xFFD2A8FF),
        brightCyan: const Color(0xFF89DDFF),
        brightWhite: const Color(0xFFFFFFFF),
        searchHitBackground: const Color(0x66FFD54F),
        searchHitBackgroundCurrent: const Color(0x99FFB300),
        searchHitForeground: const Color(0xFF000000),
      );

  @override
  Widget build(BuildContext context) {
    final s = _session;
    final bg = Color(_hub.background.value);
    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Column(
          children: [
            _sessionBar(bg),
            Expanded(
              child: s == null
                  ? const Center(
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : GestureDetector(
                      onTap: () => _focus.requestFocus(),
                      onLongPress: _copySelection,
                      child: TerminalView(
                        s.terminal,
                        controller: _controller,
                        focusNode: _focus,
                        autofocus: true,
                        textStyle: TerminalStyle(
                          fontSize: _hub.fontSize.value,
                          fontFamily: 'monospace',
                        ),
                        theme: _theme(),
                      ),
                    ),
            ),
            _keysRow(bg),
          ],
        ),
      ),
    );
  }

  /// 会话条：切换 / 新建 / 关闭，兼当返回
  ///
  /// 保持细条：终端里每一像素都该留给内容，所以只有 32 高、没有标题文字，
  /// 关闭是标签上的 X（长按也可以，但不再依赖它）
  Widget _sessionBar(Color bg) {
    return Container(
      height: 32,
      color: Color.lerp(bg, Colors.white, 0.06),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: IconButton(
              padding: EdgeInsets.zero,
              iconSize: 16,
              icon: const Icon(Icons.arrow_back, color: Colors.white70),
              tooltip: '返回（会话保留）',
              onPressed: widget.onBack,
            ),
          ),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final s in _hub.sessions)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _hub.active.value = _hub.sessions.indexOf(s);
                        _session = s;
                        _controller = TerminalController();
                      }),
                      child: Container(
                        padding: const EdgeInsets.only(left: 8, right: 2),
                        height: 24,
                        decoration: BoxDecoration(
                          color: identical(s, _session)
                              ? const Color(0xFF202020)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              s.title,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontFamily: 'monospace',
                                color: identical(s, _session)
                                    ? Colors.white
                                    : Colors.white54,
                              ),
                            ),
                            InkWell(
                              onTap: () => setState(() {
                                _hub.close(s);
                                _session = _hub.sessions.isEmpty
                                    ? null
                                    : _hub.current;
                                _controller = TerminalController();
                              }),
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: Icon(Icons.close,
                                    size: 11,
                                    color: identical(s, _session)
                                        ? Colors.white70
                                        : Colors.white38),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 30,
            child: IconButton(
              padding: EdgeInsets.zero,
              iconSize: 16,
              icon: const Icon(Icons.add, color: Colors.white70),
              tooltip: '新开会话',
              onPressed: () async {
                final s = await _hub.newSession();
                if (!mounted) return;
                setState(() {
                  _session = s;
                  _controller = TerminalController();
                });
              },
            ),
          ),
          SizedBox(
            width: 30,
            child: IconButton(
              padding: EdgeInsets.zero,
              iconSize: 16,
              icon: const Icon(Icons.palette_outlined, color: Colors.white70),
              tooltip: '字号与配色',
              onPressed: _appearance,
            ),
          ),
        ],
      ),
    );
  }

  Widget _key(String label, String seq,
      {bool active = false, VoidCallback? onLongPress, VoidCallback? onTap}) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: GestureDetector(
          onLongPress: onLongPress,
          onTap: onTap ?? () => _send(seq),
          child: Container(
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? const Color(0xFF3A5BA8) : const Color(0xFF202020),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(label,
                style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: active ? Colors.white : const Color(0xFFD0D0D0))),
          ),
        ),
      ),
    );
  }

  /// Termux 那排键：两行，CTRL/ALT 粘滞，长按任意键出扩展面板
  Widget _keysRow(Color bg) {
    return Container(
      color: Color.lerp(bg, Colors.white, 0.09),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            _key('ESC', '\x1b', onLongPress: _extraKeys),
            _key('TAB', '\t', onLongPress: _extraKeys),
            _key('CTRL', '',
                active: _ctrl,
                onTap: () => _toggleMod('ctrl'),
                onLongPress: _extraKeys),
            _key('ALT', '',
                active: _alt,
                onTap: () => _toggleMod('alt'),
                onLongPress: _extraKeys),
            _key('←', '\x1b[D', onLongPress: _extraKeys),
            _key('↓', '\x1b[B', onLongPress: _extraKeys),
            _key('↑', '\x1b[A', onLongPress: _extraKeys),
            _key('→', '\x1b[C', onLongPress: _extraKeys),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            _key('-', '-'),
            _key('/', '/'),
            _key('|', '|'),
            _key('~', '~'),
            _key('复制', '', onTap: _copySelection),
            _key('粘贴', '', onTap: _paste),
            _key('键盘', '', onTap: () {
              SystemChannels.textInput.invokeMethod<void>('TextInput.show');
              _focus.requestFocus();
            }),
          ]),
        ],
      ),
    );
  }
}
