import 'package:flutter/material.dart';

import '../speech/tts.dart';
import '../store.dart';
import '../theme.dart';

/// 语音设置：朗读回复的开关与语速
///
/// 朗读用系统 TTS，没有账号也没有云端配置，所以这一页只有「念不念」
/// 「念多快」两件事，再加一个试听，让用户当场听出效果。
class SpeechSettingsPage extends StatefulWidget {
  const SpeechSettingsPage({super.key});

  @override
  State<SpeechSettingsPage> createState() => _SpeechSettingsPageState();
}

class _SpeechSettingsPageState extends State<SpeechSettingsPage> {
  /// 试听句用鲸鲸平时的口气，听一耳朵就知道像不像她
  static const String _sample = '你好呀，我是鲸鲸，今天也要好好吃饭';

  bool _enabled = false;
  double _rate = 0.5;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final enabled = await Store.ttsEnabled();
    final rate = await Store.ttsRate();
    // 进页面就把引擎备好：试听点下去要立刻出声，不能等点了才去建引擎
    await TtsService.instance.init();
    await TtsService.instance.setRate(rate);
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _rate = rate;
      _loaded = true;
    });
  }

  /// 开关立即响应、随后落盘；关掉时顺手停住正在念的句子，
  /// 否则用户已经关了「朗读回复」，手机上还在念上一段
  Future<void> _setEnabled(bool value) async {
    setState(() => _enabled = value);
    await Store.setTtsEnabled(value);
    if (!value) await TtsService.instance.stop();
  }

  /// 拖动时只更新显示，松手才写盘并下发引擎：
  /// 每动一格就重设语速会让引擎重新排队，试听反而卡顿
  Future<void> _commitRate(double value) async {
    // 滑块分 16 档，算出来会带 0.30000000000000004 这类尾巴，先收敛到两位
    final clamped = value.clamp(TtsService.minRate, TtsService.maxRate);
    final rate = (clamped * 100).roundToDouble() / 100;
    await Store.setTtsRate(rate);
    await TtsService.instance.setRate(rate);
  }

  /// 用滑块上的当前值念，不读 Store：用户可能刚拖完手还没松，
  /// 试听要念出他眼前看到的速度
  Future<void> _preview() async {
    await TtsService.instance.setRate(_rate);
    await TtsService.instance.speak(_sample);
  }

  Future<void> _stop() => TtsService.instance.stop();

  @override
  Widget build(BuildContext context) {
    final ready = TtsService.instance.ready;
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('语音')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _title('朗读'),
          _card([
            SwitchListTile(
              value: _enabled,
              onChanged: _loaded ? (v) => _setEnabled(v) : null,
              title: const Text('朗读回复', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                '开启后，鲸鲸的新回复会自动朗读',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
              ),
              dense: true,
            ),
          ]),
          _caption('关掉之后只保留手动试听'),
          const SizedBox(height: 20),
          _title('语速'),
          _card([
            ListTile(
              dense: true,
              title: const Text('朗读快慢', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                '拖动调整朗读快慢',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
              ),
              trailing: Text(
                '${(_rate * 100).round()}%',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: WhaleColors.blue,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Slider(
                value: _rate,
                min: TtsService.minRate,
                max: TtsService.maxRate,
                divisions: 16,
                onChanged: _loaded ? (v) => setState(() => _rate = v) : null,
                onChangeEnd: _loaded ? (v) => _commitRate(v) : null,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('20% 慢',
                      style: TextStyle(fontSize: 10, color: WhaleColors.textGrey)),
                  Text('100% 快',
                      style: TextStyle(fontSize: 10, color: WhaleColors.textGrey)),
                ],
              ),
            ),
          ]),
          _caption('20% 最慢，100% 是引擎支持的最快语速；默认 50%'),
          const SizedBox(height: 20),
          _title('试听'),
          _card([
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: FilledButton(
                            onPressed: _loaded ? _preview : null,
                            child: const Text('试听'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: OutlinedButton(
                            onPressed: _loaded ? _stop : null,
                            child: const Text('停止'),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    ready ? '试听会用上面的语速朗读示例句' : '系统语音尚未就绪，请检查系统设置里的语音引擎',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      color: ready ? WhaleColors.textGrey : WhaleColors.warn,
                    ),
                  ),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 16),
          Text(
            '朗读使用系统语音，离线可用\n'
            '部分手机需要先在系统设置里下载中文语音包，否则只能用系统默认语种朗读',
            style: TextStyle(
              fontSize: 11,
              height: 1.7,
              color: WhaleColors.textGrey,
            ),
          ),
        ],
      ),
    );
  }

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        color: WhaleColors.textGrey,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _caption(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
    child: Text(
      text,
      style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
    ),
  );

  Widget _card(List<Widget> children) => Container(
    decoration: BoxDecoration(
      color: WhaleColors.surface,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(children: children),
  );
}
