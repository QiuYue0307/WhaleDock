import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/design/tokens/motion.dart';
import 'package:whaledock/theme/motion.dart';
import 'package:whaledock/theme/tokens.dart';

void main() {
  test('WD 间距名字与值一致', () {
    expect(WD.gap3, 3);
    expect(WD.gap6, 6);
    expect(WD.gap10, 10);
    expect(WD.gap12, 12);
    expect(WD.gap18, 18);
  });

  test('WD 动效转发到统一的 AppMotion token', () {
    expect(WD.pressMs, AppMotion.press);
    expect(WD.fastMs, AppMotion.fast);
    expect(WD.stdMs, AppMotion.standard);
    expect(WD.foldMs, AppMotion.fold);
    expect(WD.capsuleMs, AppMotion.capsule);
    expect(WD.switchCurve, AppMotion.enter);
  });

  test('排序：press < fast < standard < slow', () {
    expect(MotionTokens.press < MotionTokens.fast, isTrue);
    expect(MotionTokens.fast < MotionTokens.standard, isTrue);
    expect(MotionTokens.standard < MotionTokens.slow, isTrue);
  });
}
