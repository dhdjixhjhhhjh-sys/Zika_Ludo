import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zika_ludo/main.dart';

void main() {
  testWidgets('ZikaApp builds its root MaterialApp without Firebase setup',
      (WidgetTester tester) async {
    await tester.pumpWidget(const ZikaApp(firebaseReady: false));

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(Directionality), findsWidgets);
  });
}
