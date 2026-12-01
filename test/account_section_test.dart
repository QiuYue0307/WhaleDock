import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/widgets/account_section.dart';

void main() {
  testWidgets('余额卡空 Key 时显示填写 Key 并回调', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AccountSection(
            riceFill: 0.5,
            apiKey: '',
            balance: null,
            loading: false,
            queried: false,
            failed: false,
            rollFrom: null,
            rollTo: null,
            zeroed: false,
            riceKey: GlobalKey(),
            onPoke: (_, __) {},
            bubbleText: null,
            onTapCharacter: () {},
            onOpenAccounting: () {},
            onEditKey: () => taps++,
            onEggQuery: () {},
            flashOk: false,
            onOpenPlatform: () {},
            onTopUp: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('填写 Key'), findsOneWidget);
    await tester.tap(find.text('填写 Key'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
