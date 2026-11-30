import 'dart:convert';

/// 挂件素材包（鲸坞自有格式，兼容以后扩展 sprite sheet）
///
/// 当前版本：每个动画由若干张独立 PNG 组成；以后换成横向 sprite sheet 时
/// 只需扩展 [PetAnimation] 的解析，播放器不用改。
class PetPack {
  final String id;
  final String name;
  final int canvasW;
  final int canvasH;
  final bool pixelArt;
  final Map<String, PetAnimation> animations;
  final Map<String, String> states;

  const PetPack({
    required this.id,
    required this.name,
    required this.canvasW,
    required this.canvasH,
    required this.pixelArt,
    required this.animations,
    required this.states,
  });

  static PetPack parse(String raw, {String base = 'assets/pet2'}) {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final canvas = (j['canvas'] as Map?) ?? const {};
    final animations = <String, PetAnimation>{};
    final anims = (j['animations'] as Map?) ?? const {};
    for (final e in anims.entries) {
      if (e.value is Map) {
        animations[e.key] = PetAnimation.parse(
          e.value as Map<String, dynamic>,
          base: base,
        );
      }
    }
    final states = <String, String>{};
    final rawStates = (j['states'] as Map?) ?? const {};
    for (final e in rawStates.entries) {
      states[e.key] = e.value.toString();
    }
    return PetPack(
      id: j['id']?.toString() ?? 'pack',
      name: j['name']?.toString() ?? '鲸鲸',
      canvasW: (canvas['w'] as num?)?.toInt() ?? 384,
      canvasH: (canvas['h'] as num?)?.toInt() ?? 576,
      pixelArt: j['pixelArt'] == true,
      animations: animations,
      states: states,
    );
  }

  PetAnimation? animationFor(String state) {
    final name = states[state] ?? state;
    return animations[name] ?? animations['idle'];
  }
}

/// 一段动画：files + 每帧时长（ms）+ 是否循环
class PetAnimation {
  final List<String> assets;
  final List<int> durations;
  final bool loop;

  const PetAnimation({
    required this.assets,
    required this.durations,
    required this.loop,
  });

  int get totalMs => durations.fold(0, (a, b) => a + b);

  static PetAnimation parse(Map<String, dynamic> j, {required String base}) {
    final files = ((j['files'] as List?) ?? const [])
        .map((f) => '$base/${f.toString()}')
        .toList();
    final frames = (j['frames'] as List?) ?? const [];
    final durations = <int>[];
    for (var i = 0; i < files.length; i++) {
      var ms = 400;
      if (i < frames.length && frames[i] is Map) {
        ms = ((frames[i] as Map)['ms'] as num?)?.toInt() ?? 400;
      }
      durations.add(ms == 0 ? 400 : ms);
    }
    if (files.isEmpty) {
      return const PetAnimation(assets: [], durations: [], loop: true);
    }
    return PetAnimation(
      assets: files,
      durations: durations,
      loop: j['loop'] != false,
    );
  }
}
