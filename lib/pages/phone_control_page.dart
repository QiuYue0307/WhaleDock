import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';
import '../store.dart';
import '../util/phone_bridge.dart';
import '../util/phone_control.dart';

/// 手机操控：开启无障碍服务后，引擎可以读屏并执行点按、滑动、返回
///
/// Android 不允许应用自动开启无障碍，这里只负责解释、跳系统设置与自检；
/// 开启后由引擎把操作落成工具调用，页面本身不做自动点击。
class PhoneControlPage extends StatefulWidget {
  const PhoneControlPage({super.key});

  @override
  State<PhoneControlPage> createState() => _PhoneControlPageState();
}

class _PhoneControlPageState extends State<PhoneControlPage>
    with WidgetsBindingObserver {
  bool _ready = false;
  String _screen = '';
  bool _busy = false;
  bool _bridge = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final ready = await PhoneControl.ready();
    final bridge = await Store.phoneBridge();
    if (!mounted) return;
    setState(() {
      _ready = ready;
      _bridge = bridge && PhoneBridge.running;
    });
  }

  Future<void> _setBridge(bool on) async {
    if (on) {
      final ok = await PhoneBridge.start();
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('桥启动失败，请确认无障碍服务已开启')));
        return;
      }
      await Store.setPhoneBridge(true);
      setState(() => _bridge = true);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已允许引擎调用；重启引擎后工具才会加载')));
    } else {
      await PhoneBridge.stop();
      await Store.setPhoneBridge(false);
      if (mounted) setState(() => _bridge = false);
    }
  }

  Future<void> _readScreen() async {
    setState(() => _busy = true);
    final text = await PhoneControl.screen();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _screen = text;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('手机操控')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              WD.pagePadding,
              WD.gap12,
              WD.pagePadding,
              WD.gap18,
            ),
            children: [
              _statusCard(),
              const SizedBox(height: WD.gap10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: WhaleColors.surface,
                  borderRadius: BorderRadius.circular(WD.cardRadius),
                ),
                child: SwitchListTile(
                  value: _bridge,
                  onChanged: _ready ? _setBridge : null,
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(
                    Icons.link,
                    size: 20,
                    color: WhaleColors.blue,
                  ),
                  title: Text(
                    '允许引擎调用手机操控',
                    style: TextStyle(fontSize: WD.fontBody),
                  ),
                  subtitle: Text(
                    _bridge
                        ? '桥已开启；引擎重启后 AI 可以使用读屏与点按工具'
                        : '开启后 AI 能读屏并执行点按、滑动、输入；随时可关',
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: WD.gap12),
              Text(
                '能做什么',
                style: TextStyle(
                  fontSize: WD.fontAux,
                  fontWeight: FontWeight.w600,
                  color: WhaleColors.textPrimary,
                ),
              ),
              const SizedBox(height: WD.gap6),
              Text(
                '开启后，引擎可以读取当前屏幕的文字与控件位置，并按指令点按、滑动、返回或输入。'
                '读取和动作只在指令执行时发生；随时可以在系统设置里关闭，关闭后立即失效。'
                '银行与支付类页面、密码与验证码输入框不会被自动操作。',
                style: TextStyle(
                  fontSize: WD.fontAux,
                  height: 1.7,
                  color: WhaleColors.textGrey,
                ),
              ),
              if (_ready) ...[
                const SizedBox(height: WD.gap12),
                FilledButton.tonal(
                  onPressed: _busy ? null : _readScreen,
                  child: Text(_busy ? '读取中' : '读取当前屏幕（自检）'),
                ),
                if (_screen.isNotEmpty) ...[
                  const SizedBox(height: WD.gap10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: WhaleColors.surface,
                      borderRadius: BorderRadius.circular(WD.cardRadius),
                    ),
                    child: SelectableText(
                      _screen,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.6,
                        color: WhaleColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(WD.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _ready ? Icons.check_circle : Icons.accessible_forward,
                size: 20,
                color: _ready ? WhaleColors.ok : WhaleColors.blue,
              ),
              const SizedBox(width: WD.gap10),
              Expanded(
                child: Text(
                  _ready ? '无障碍服务已开启' : '无障碍服务未开启',
                  style: TextStyle(
                    fontSize: WD.fontBody,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
              ),
              FilledButton.tonal(
                onPressed: () async {
                  await PhoneControl.openSettings();
                  await _refresh();
                },
                child: Text(_ready ? '系统设置' : '去开启'),
              ),
            ],
          ),
          if (!_ready) ...[
            const SizedBox(height: WD.gap6),
            Text(
              '在系统设置里找到「鲸坞」并开启无障碍服务；开启后回到本页会自动刷新状态',
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textGrey,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
