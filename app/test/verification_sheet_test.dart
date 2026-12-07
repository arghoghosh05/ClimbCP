import 'dart:async';

import 'package:climbcp/data/models.dart';
import 'package:climbcp/data/repositories.dart';
import 'package:climbcp/features/profile/verification_sheet.dart';
import 'package:climbcp/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeVerificationRepository implements HandleRepository {
  Map<String, dynamic> startResult = {
    'status': 'pending',
    'code': 'CLIMB-ABC123',
    'method': 'profile_field',
    'expires_at': DateTime.now()
        .add(const Duration(minutes: 5))
        .toIso8601String(),
  };
  Map<String, dynamic> checkResult = {'status': 'mismatch', 'attempts_left': 4};
  Map<String, dynamic> syncResult = {'queued': true, 'job_status': 'queued'};
  Completer<Map<String, dynamic>>? checkCompleter;
  int submissionCount = 29;
  bool failCheck = false;

  @override
  Future<void> addHandle(String handle) async {}
  @override
  Future<bool> handleExists(String handle) async => true;
  @override
  Future<List<HandleRow>> listHandles() async => [];
  @override
  Future<void> removeHandle(String id) async {}
  @override
  Future<Map<String, dynamic>> startVerification(
    String handleId, {
    String method = 'profile_field',
  }) async => {...startResult, 'method': method};
  @override
  Future<Map<String, dynamic>> checkVerification(String handleId) async {
    if (failCheck) throw StateError('Codeforces unavailable');
    return checkCompleter?.future ?? checkResult;
  }

  @override
  Future<Map<String, dynamic>> getSyncStatus(String handleId) async =>
      syncResult;
  @override
  Future<Map<String, dynamic>> requestSync(String handleId) async => {};
  @override
  Future<int> submissionsCount(String handleId) async => submissionCount;
}

Widget sheetApp(FakeVerificationRepository repository) {
  return MaterialApp(
    theme: bundledFontTheme(),
    home: Scaffold(
      body: VerificationSheet(
        handle: HandleRow(
          id: 'handle-1',
          platform: 'codeforces',
          handle: 'tourist',
          status: 'unverified',
        ),
        repository: repository,
      ),
    ),
  );
}

ThemeData bundledFontTheme() {
  final theme = buildAppTheme();
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'Cousine'),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'Cousine'),
  );
}

Future<void> startChallenge(
  WidgetTester tester,
  FakeVerificationRepository repository,
) async {
  await tester.pumpWidget(sheetApp(repository));
  await tester.pumpAndSettle();
  await tester.tap(find.text('START VERIFICATION'));
  await tester.pump();
}

void main() {
  testWidgets('shows numbered profile instructions and code copy state', (
    tester,
  ) async {
    final repository = FakeVerificationRepository();
    await tester.pumpWidget(sheetApp(repository));
    await tester.pumpAndSettle();
    expect(find.textContaining('1. CHOOSE'), findsOneWidget);

    await tester.tap(find.text('START VERIFICATION'));
    await tester.pump();
    expect(find.text('CLIMB-ABC123'), findsOneWidget);
    expect(find.text('COPY'), findsOneWidget);
    expect(find.textContaining('FIRST NAME'), findsOneWidget);
    expect(find.text('CHECK NOW'), findsOneWidget);
  });

  testWidgets('compile-error method shows the assigned problem', (
    tester,
  ) async {
    final repository = FakeVerificationRepository()
      ..startResult = {
        'status': 'pending',
        'code': 'CLIMB-ABC123',
        'problem_key': '4A',
        'expires_at': DateTime.now()
            .add(const Duration(minutes: 5))
            .toIso8601String(),
      };
    await tester.pumpWidget(sheetApp(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('COMPILE ERROR'));
    await tester.pump();
    await tester.tap(find.text('START VERIFICATION'));
    await tester.pump();
    expect(
      find.textContaining('SUBMIT NON-COMPILING CODE TO 4A'),
      findsOneWidget,
    );
  });

  testWidgets('shows busy when challenge creation is rate limited', (
    tester,
  ) async {
    final repository = FakeVerificationRepository()
      ..startResult = {'status': 'rate_limited'};
    await startChallenge(tester, repository);
    expect(find.textContaining('CF IS BUSY'), findsOneWidget);
  });

  testWidgets('shows checking, busy, mismatch, expired, and not-found states', (
    tester,
  ) async {
    final repository = FakeVerificationRepository();
    await startChallenge(tester, repository);
    repository.checkCompleter = Completer<Map<String, dynamic>>();
    await tester.tap(find.text('CHECK NOW'));
    await tester.pump();
    expect(find.text('CHECKING'), findsOneWidget);
    repository.checkCompleter!.complete({'status': 'busy'});
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('CF IS BUSY'), findsOneWidget);

    repository.checkCompleter = null;
    repository.checkResult = {'status': 'mismatch', 'attempts_left': 3};
    await tester.tap(find.text('CHECK NOW'));
    await tester.pump();
    expect(find.text('CODE NOT FOUND. ATTEMPTS LEFT 3'), findsOneWidget);

    repository.checkResult = {'status': 'expired'};
    await tester.tap(find.text('CHECK NOW'));
    await tester.pump();
    expect(find.text('RESTART'), findsOneWidget);

    repository.checkResult = {'status': 'not_found'};
    await tester.tap(find.text('RESTART'));
    await tester.pump();
    await tester.tap(find.text('CHECK NOW'));
    await tester.pump();
    expect(find.text('HANDLE NOT FOUND.'), findsOneWidget);
  });

  testWidgets('shows verified sync status and submissions after success', (
    tester,
  ) async {
    final repository = FakeVerificationRepository()
      ..checkResult = {'status': 'verified'};
    await startChallenge(tester, repository);
    await tester.tap(find.text('CHECK NOW'));
    await tester.pump();
    await tester.pump();
    expect(find.text('VERIFIED'), findsOneWidget);
    expect(find.text('SYNC QUEUE: RUNNING'), findsOneWidget);
    expect(find.text('SUBMISSIONS: 29'), findsOneWidget);
  });

  testWidgets('surfaces verification API errors', (tester) async {
    final repository = FakeVerificationRepository()..failCheck = true;
    await startChallenge(tester, repository);
    await tester.tap(find.text('CHECK NOW'));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('COULD NOT CHECK VERIFICATION. TRY AGAIN.'),
      findsOneWidget,
    );
  });
}
