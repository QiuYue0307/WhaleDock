import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/container/engine_state.dart';
import 'package:whaledock/service/manager.dart';

void main() {
  test('启动失败按类型分类', () {
    expect(classifyEngineFailure('权限不足').kind, EngineFailureKind.permission);
    expect(classifyEngineFailure('invalid api key').kind, EngineFailureKind.credential);
    expect(classifyEngineFailure('引擎在 40 秒内没有就绪').kind, EngineFailureKind.timeout);
    expect(classifyEngineFailure('端口被占用').kind, EngineFailureKind.port);
    expect(classifyEngineFailure('运行时缺失').kind, EngineFailureKind.missing);
    expect(classifyEngineFailure('未知错误').kind, EngineFailureKind.unknown);
  });

  test('附加服务状态映射', () {
    expect(mapServicePhase(ServicePhase.running), EngineStatus.ready);
    expect(mapServicePhase(ServicePhase.starting), EngineStatus.starting);
    expect(mapServicePhase(ServicePhase.stopped), EngineStatus.stopped);
  });
}
