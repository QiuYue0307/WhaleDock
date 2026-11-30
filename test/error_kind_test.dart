import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/chat/error_kind.dart';

void main() {
  test('鉴权类错误', () {
    expect(classifyChatError('HTTP 401 Unauthorized'), ChatErrorKind.auth);
    expect(classifyChatError('invalid api key'), ChatErrorKind.auth);
  });

  test('网络与引擎类错误', () {
    expect(classifyChatError('WebSocket closed'), ChatErrorKind.network);
    expect(classifyChatError('connection timeout'), ChatErrorKind.network);
    expect(classifyChatError('引擎未运行'), ChatErrorKind.engine);
  });

  test('未知错误兜底', () {
    expect(classifyChatError('something odd'), ChatErrorKind.unknown);
  });
}
