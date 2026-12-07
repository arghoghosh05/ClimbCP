import 'package:climbcp/data/models.dart';
import 'package:climbcp/data/repositories.dart';
import 'package:climbcp/features/profile/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeHandleRepository implements HandleRepository {
  @override
  Future<void> addHandle(String handle) async {}

  @override
  Future<bool> handleExists(String handle) async => true;

  @override
  Future<List<HandleRow>> listHandles() async => [];

  @override
  Future<void> removeHandle(String id) async {}
  @override
  Future<Map<String, dynamic>> startVerification(String handleId, {String method = 'profile_field'}) async => {};
  @override
  Future<Map<String, dynamic>> checkVerification(String handleId) async => {};
  @override
  Future<Map<String, dynamic>> getSyncStatus(String handleId) async => {};
  @override
  Future<Map<String, dynamic>> requestSync(String handleId) async => {};
  @override
  Future<int> submissionsCount(String handleId) async => 0;
}

void main() {
  testWidgets('add handle rejects invalid format', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AddHandleSheet(
          repository: FakeHandleRepository(),
          onAdded: () async {},
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField), 'ab');
    await tester.tap(find.text('ADD UNVERIFIED'));
    await tester.pump();
    expect(find.textContaining('HANDLE MUST MATCH'), findsOneWidget);
  });
}
