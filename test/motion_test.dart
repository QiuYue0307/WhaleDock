import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/widgets/motion.dart';

void main() {
  testWidgets('AppearOnce 最终显示内容', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AppearOnce(child: Text('鲸鲸')))),
    );
    await tester.pumpAndSettle();
    expect(find.text('鲸鲸'), findsOneWidget);
  });

  testWidgets('Pressable 触发 onTap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Pressable(
            onTap: () => taps++,
            child: const Text('按钮'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('按钮'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
