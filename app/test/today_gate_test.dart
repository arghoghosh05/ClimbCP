import 'package:climbcp/features/placeholders_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('verified handle does not show the verification gate', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: TodayGateScreen(hasVerifiedHandle: () async => true)),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('VERIFIED HANDLE CONNECTED. SEE STATS FOR SYNCED PROGRESS.'),
      findsOneWidget,
    );
    expect(find.text('VERIFY A HANDLE'), findsNothing);
  });

  testWidgets('unverified account keeps the verification gate', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: TodayGateScreen(hasVerifiedHandle: () async => false)),
    );
    await tester.pumpAndSettle();

    expect(find.text('VERIFY A HANDLE'), findsNWidgets(2));
  });
}
