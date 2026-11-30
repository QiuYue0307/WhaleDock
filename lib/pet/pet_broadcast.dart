import 'dart:math';

import '../store.dart';
import 'pet_sound.dart';
import 'pet_view.dart';

/// 挂件播报：请求开始、结束、等待确认等用随机话术说一声
///
/// 文案口语化、带一点跑偏，是鲸鲸的人设；称呼统一读设置（默认「老大」），
/// 占位符 {user} 在播报前替换。其他界面的提示不从这里取，保持书面。
class PetBroadcast {
  static final Random _rand = Random();
  static String _alias = '老大';

  static Future<void> _loadAlias() async {
    try {
      _alias = await Store.userAlias();
    } catch (_) {}
  }

  static String _pick(List<String> pool) {
    final t = pool[_rand.nextInt(pool.length)];
    return t.replaceAll('{user}', _alias);
  }

  static Future<void> _say(List<String> pool) async {
    await _loadAlias();
    PetOverlay.say(_pick(pool));
  }

  static const _start = [
    '{user}，活儿来了，我去办了',
    '{user}，这就去，别催',
    '收到收到，{user} 稍等',
    '{user}，开工了，等我一会儿',
  ];

  static const _done = [
    '办完了{user}，这次花了 {tokens} token，用了 {seconds} 秒',
    '{user}，搞定，{seconds} 秒、{tokens} token 就这点事',
    '完事，{user}，用了 {tokens} token，花了 {seconds} 秒',
    '{user}，办妥了，账单是 {tokens} token',
  ];

  static const _review = [
    '{user}，这个需要你过目一下',
    '{user}，你看看是不是这样',
    '有东西等{user}拍板，我不乱动',
    '{user}，拿不准，先问你一句',
  ];

  static const _question = [
    '{user}，有个问题得你回答',
    '{user}，卡在问题上了，回我一句',
    '等你选一下呢，{user}',
  ];

  static const _failed = [
    '{user}，办砸了，我看看日志去',
    '出岔子了{user}，我查查原因',
    '{user}，这次没成，等我收拾一下',
  ];

  static Future<void> start() {
    PetSound.poke();
    return _say(_start);
  }

  static Future<void> done({required int tokens, required int seconds}) async {
    PetSound.taskEnd();
    await _loadAlias();
    final text = _pick(
      _done,
    ).replaceAll('{tokens}', '$tokens').replaceAll('{seconds}', '$seconds');
    PetOverlay.say(text);
  }

  static Future<void> review() {
    PetSound.approve();
    return _say(_review);
  }

  static Future<void> question() {
    PetSound.ask();
    return _say(_question);
  }

  static Future<void> failed() {
    PetSound.ask();
    return _say(_failed);
  }
}
