import 'package:climbcp/features/sign_in_screen.dart';
import 'package:climbcp/data/repositories.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.fail = false});
  final bool fail;

  @override
  Future<bool> ensureProfile() async => false;

  @override
  Future<bool> signInWithGoogle() async {
    if (fail) throw Exception('auth failed');
    return true;
  }

  @override
  Future<void> signOut() async {}
}

void main() {
  testWidgets('sign-in idle state', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [authRepositoryProvider.overrideWithValue(FakeAuthRepository())],
      child: const MaterialApp(home: SignInScreen()),
    ));
    expect(find.text('CONTINUE WITH GOOGLE'), findsOneWidget);
  });

  testWidgets('sign-in error state', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [authRepositoryProvider.overrideWithValue(FakeAuthRepository(fail: true))],
      child: const MaterialApp(home: SignInScreen()),
    ));
    await tester.tap(find.text('CONTINUE WITH GOOGLE'));
    await tester.pump();
    expect(find.text('AUTH FAILED. TRY AGAIN.'), findsOneWidget);
  });
}
