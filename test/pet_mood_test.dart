import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/pet/pet_mood.dart';
import 'package:whaledock/pet/pet_pack.dart';

void main() {
  test('高优先级状态不会被低优先级覆盖', () {
    final mood = PetMood();
    final t0 = DateTime(2026, 1, 1, 12);
    mood.apply(PetSignal.error, t0);
    expect(mood.state, 'error');
    mood.apply(PetSignal.streaming, t0.add(const Duration(seconds: 1)));
    expect(mood.state, 'error');
    mood.apply(PetSignal.turnEnd, t0.add(const Duration(seconds: 7)));
    expect(mood.state, 'idle');
  });

  test('工具执行进入 working，回合结束回 idle', () {
    final mood = PetMood();
    final t0 = DateTime(2026, 1, 1, 12);
    mood.apply(PetSignal.toolStart, t0);
    expect(mood.state, 'working');
    mood.apply(PetSignal.turnEnd, t0.add(const Duration(seconds: 1)));
    mood.tick(t0.add(const Duration(seconds: 4)));
    expect(mood.state, 'idle');
  });

  test('素材包解析出状态与帧时长', () {
    const raw = '''
{
 "schema":1,"id":"w","name":"鲸鲸","canvas":{"w":384,"h":576},
 "animations":{
   "idle":{"files":["idle.png","breath_1.png"],"frames":[{"i":0,"ms":1000},{"i":1,"ms":500}],"loop":true}
 },
 "states":{"idle":"idle","thinking":"idle"}
}
''';
    final pack = PetPack.parse(raw, base: 'assets/pet2');
    expect(pack.canvasW, 384);
    expect(pack.animationFor('thinking')!.assets.length, 2);
    expect(pack.animationFor('thinking')!.totalMs, 1500);
  });
}
