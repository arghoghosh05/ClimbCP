import 'package:climbcp/data/models.dart';
import 'package:climbcp/data/repositories.dart';
import 'package:climbcp/features/lookup/lookup_screen.dart';
import 'package:climbcp/widgets/primitives.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeLookupRepository implements LookupRepository {
  FakeLookupRepository(this.result);
  final LookupResult result;

  @override
  Future<LookupResult> lookup(String handle) async => result;

  @override
  Future<List<String>> recentSearches() async => const [];

  @override
  Future<void> rememberSearch(String handle) async {}
}

void main() {
  testWidgets('lookup not-found state', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [lookupRepositoryProvider.overrideWithValue(
        FakeLookupRepository(LookupResult(status: 'not_found')),
      )],
      child: const MaterialApp(home: Scaffold(body: LookupScreen())),
    ));
    await tester.enterText(find.byType(TextField), 'tourist');
    await tester.tap(find.widgetWithText(AppButton, 'LOOKUP'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('HANDLE NOT FOUND.'), findsOneWidget);
  });

  testWidgets('lookup busy state', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [lookupRepositoryProvider.overrideWithValue(
        FakeLookupRepository(LookupResult(status: 'busy', retryAfterS: 10)),
      )],
      child: const MaterialApp(home: Scaffold(body: LookupScreen())),
    ));
    await tester.enterText(find.byType(TextField), 'tourist');
    await tester.tap(find.widgetWithText(AppButton, 'LOOKUP'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('CF IS BUSY. RETRY IN 10S'), findsOneWidget);
  });
}
