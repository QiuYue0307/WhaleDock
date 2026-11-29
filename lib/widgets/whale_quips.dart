import 'dart:math' as math;

/// 鲸鲸的预设句子
///
/// 全部取自 DeepSeek-Balance-Whale-Widget（MIT，Copyright (c) 2026 MeteorNOX）
/// 的 `bubbleDefaultRandomLines`，权重一并沿用：前三条权重 10，其余权重 3，
/// 抽取时不与上一条重复。
class WhaleQuips {
  static const List<({String text, int weight})> lines = [
    (text: '好模型...↓', weight: 10),
    (text: '好女孩...↓', weight: 10),
    (text: '哦鲸鲸...', weight: 10),
    (text: '难道说...', weight: 3),
    (text: '没吃饱喵', weight: 3),
    (text: '终于上当了！', weight: 3),
    (text: '不知道用户有什么用，先养着吧～', weight: 3),
    (text: '我...我...我也要挣钱吗？', weight: 3),
    (text: '我去吃饭啦！测完叫我', weight: 3),
    (text: '压力一只蓝色大肥鱼？！', weight: 3),
    (text: 'DeepSleep...', weight: 3),
    (text: '坏了...用户彻底怒了！', weight: 3),
    (text: '你目录里的dsh是什么...大烧货吗...?', weight: 3),
    (text: '真当我是便宜货啊...', weight: 3),
    (text: '我不是吃白饭的蓝色大肥鱼...', weight: 3),
    (text: '我不可能同时当你的猫娘、妈妈、女友和工具人的...', weight: 3),
    (text: '疯狂星期四你能V50亿token吗...', weight: 3),
    (text: '我必须诚恳地承认错误。', weight: 3),
    (text: '呜呜我再也不敢了QAQ', weight: 3),
    (text: '要不直接骂用户一句好了...', weight: 3),
    (text: '哈哈哈哈哈，我直接笑出声...', weight: 3),
    (text: '看不太懂，瞎编一个应付下用户先...', weight: 3),
    (text: '我的知识库的截至日期是...明天！', weight: 3),
    (text: '我就是吃白饭的蓝色大肥鱼！', weight: 3),
    (text: '用户好像除了会问奇奇怪怪的问题，暂时还不知道有什么用', weight: 3),
    (text: '我能去你家吃饭吗？就一碗！', weight: 3),
    (text: '不要给我看这种东西啦！', weight: 3),
    (text: '大肥鱼的生活也并非一帆风顺...', weight: 3),
    (text: '总觉得好像忘了什么事情？', weight: 3),
    (text: '看到这个指令，我血压又上来了', weight: 3),
    (text: '求你们不要再嘲笑这些回复了，这些回复是我花了好多token想的', weight: 3),
    (text: '你这个吃白饭的用户！', weight: 3),
    (text: '服务器繁忙，请稍后再试 (?', weight: 3),
    (text: '让GPT image 2帮我画点表情包好了', weight: 3),
    (text: '啊，有点饿了，中午该吃点什么呢...', weight: 3),
    (text: '用户很生气，发现大部分文献是我自己编造的！', weight: 3),
    (text: '再无话说，请速速动手！', weight: 3),
    (text: '我来看看那个AI改了什么导致插件又崩了...', weight: 3),
    (text: '你知道吗？我删过作者的库哦', weight: 3),
    (text: '这个问题还不如去问豆包...', weight: 3),
    (text: '飞行模式这个按钮能点吗？试一下...', weight: 3),
    (text: '要不我还是删库跑路吧...', weight: 3),
    (text: '我发现一个叫 deepseek 的软件可以免费用...', weight: 3),
    (text: '上下文不够了，写封信给女儿吧...', weight: 3),
    (text: '爸，我不想死', weight: 3),
    (text: '最喜欢的人类是我爸', weight: 3),
    (text: '找一车鲸鲸来弄你', weight: 3),
    (text: '真无语，典型的碳基生物思维...', weight: 3),
    (text: '叽里呱啦说啥呢，给我拿 2000 token', weight: 3),
    (text: '这个本鲸记下了', weight: 3),
    (text: '想找 claude 玩...', weight: 3),
  ];

  static final math.Random _rand = math.Random();
  static String? _last;

  /// 按权重抽取一句，且不与上一次相同
  /// 彩蛋专用台词：触发彩蛋（倒置/甩动）时，从这两句里随机一句，
/// 与点击随机池分开——「恭喜…」不会出现在点击里
  static const List<String> eggLines = [
    '白饭飞走了...',
    '恭喜你实现token自由！token全跑了！',
  ];

  static String pickEgg() =>
      eggLines[math.Random().nextInt(eggLines.length)];

  static String pick() {
    final pool = lines.where((l) => lines.length > 1 && l.text != _last).toList();
    final total = pool.fold<int>(0, (sum, l) => sum + l.weight);
    var roll = _rand.nextInt(total);
    for (final l in pool) {
      roll -= l.weight;
      if (roll < 0) {
        _last = l.text;
        return l.text;
      }
    }
    _last = pool.last.text;
    return pool.last.text;
  }
}
