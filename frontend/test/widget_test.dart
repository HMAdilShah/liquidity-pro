import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquidity_pro/core/widgets.dart';

void main() {
  testWidgets('a no-trade decision is labeled as no trade', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: StatusPill(label: 'NO TRADE', tone: 'muted'))));
    expect(find.text('NO TRADE'), findsOneWidget);
  });
}
