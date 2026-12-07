import 'package:climbcp/data/models.dart';
import 'package:climbcp/data/repositories.dart';
import 'package:climbcp/features/today/today_screen.dart';
import 'package:climbcp/theme/app_theme.dart';
import 'package:climbcp/widgets/primitives.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeTodayRepository implements TodayRepository {
  List<HandleRow> handles = [
    HandleRow(
      id: 'handle-1',
      platform: 'codeforces',
      handle: 'tourist',
      status: 'verified',
    ),
  ];
  TodaySnapshot snapshot = todaySnapshot();
  Map<String, dynamic> syncStatus = {};
  Map<String, dynamic> syncRequest = {'queued': true};
  bool failLoad = false;
  int syncRequests = 0;
  int ladderRequests = 0;

  @override
  Future<Map<String, dynamic>> getSyncStatus(String handleId) async {
    if (syncStatus.isNotEmpty) return syncStatus;
    return {
      'queued': snapshot.syncQueued,
      'job_status': snapshot.syncJobStatus,
      'last_synced_at': snapshot.lastSyncedAt?.toIso8601String(),
      'last_error': snapshot.lastError,
    };
  }

  @override
  Future<TodaySnapshot> load(String handleId) async {
    if (failLoad) throw StateError('fixture load error');
    return snapshot;
  }

  @override
  Future<Map<String, dynamic>> requestLadder(String handleId) async {
    ladderRequests++;
    return {'queued': true, 'ready': false};
  }

  @override
  Future<Map<String, dynamic>> requestSync(String handleId) async {
    syncRequests++;
    return syncRequest;
  }

  @override
  Future<void> touchLastSeen() async {}

  @override
  Future<List<HandleRow>> verifiedHandles() async => handles;
}

TodaySnapshot todaySnapshot({
  List<TodayLadderRow> ladder = const [],
  List<TodayTagScore> tagScores = const [],
  List<String> unexploredTags = const [],
  List<int> times = const [],
  DateTime? lastSyncedAt,
  bool syncQueued = false,
  String? syncJobStatus,
  String? lastError,
  String ladderMode = 'normal',
}) {
  return TodaySnapshot(
    localDate: '2026-12-07',
    solvedToday: 2,
    streak: 4,
    lastSyncedAt: lastSyncedAt,
    lastError: lastError,
    syncQueued: syncQueued,
    syncJobStatus: syncJobStatus,
    ladderMode: ladderMode,
    ladder: ladder,
    tagScores: tagScores,
    unexploredTags: unexploredTags,
    timeToAcSeconds: times,
  );
}

TodayLadderRow ladderRow({
  int slot = 1,
  String status = 'pending',
  String? problemKey = '1420C',
  String? name = 'Pokémon Army',
  String? index = 'C',
  int? rating = 1400,
  String? targetTag = 'math',
  String? tag2,
}) {
  return TodayLadderRow(
    slot: slot,
    status: status,
    problemKey: problemKey,
    problemName: name,
    problemIndex: index,
    rating: rating,
    targetTag: targetTag,
    tag2: tag2,
    justification:
        'Warm-up on math at 1400. Build momentum before the core problem.',
    justificationSource: 'template',
  );
}

Widget testApp(Widget child, FakeTodayRepository repository) {
  return ProviderScope(
    overrides: [todayRepositoryProvider.overrideWithValue(repository)],
    child: MaterialApp(theme: bundledFontTheme(), home: child),
  );
}

ThemeData bundledFontTheme() {
  final theme = buildAppTheme();
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'Cousine'),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'Cousine'),
  );
}

void main() {
  testWidgets('shows the verification gate when no verified handle exists', (
    tester,
  ) async {
    final repository = FakeTodayRepository()..handles = [];
    await tester.pumpWidget(testApp(const TodayScreen(), repository));
    await tester.pumpAndSettle();

    expect(find.text('VERIFY A HANDLE'), findsNWidgets(2));
    expect(find.text('DAILY LADDER'), findsNothing);
  });

  testWidgets('renders pending, solved, and unavailable ladder cards', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = FakeTodayRepository()
      ..snapshot = todaySnapshot(
        ladder: [
          ladderRow(),
          ladderRow(slot: 2, status: 'solved', problemKey: '1352A'),
          ladderRow(
            slot: 3,
            status: 'unavailable',
            problemKey: null,
            name: null,
            index: null,
            rating: null,
            targetTag: null,
          ),
        ],
        unexploredTags: ['graphs', 'dp'],
        times: [120, 600, 2400],
        lastSyncedAt: DateTime.now(),
      );
    await tester.pumpWidget(testApp(const TodayScreen(), repository));
    await tester.pumpAndSettle();

    expect(find.text('SOLVED TODAY: 2'), findsOneWidget);
    expect(find.text('STREAK 4'), findsOneWidget);
    expect(find.text('AC'), findsOneWidget);
    expect(find.text('NO MATCH TODAY'), findsOneWidget);
    expect(find.text('OPEN PROBLEM'), findsNWidgets(2));
    expect(find.text('UNEXPLORED'), findsOneWidget);
    expect(find.text('NEED 3 SCORED TAGS'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('MEDIAN 10M'), 300);
    expect(find.text('MEDIAN 10M'), findsOneWidget);
    expect(find.text('SYNCED RECENTLY'), findsNWidgets(2));
  });

  testWidgets('shows loading request status and completes sync polling', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 7, 12);
    final repository = FakeTodayRepository()
      ..snapshot = todaySnapshot(
        ladder: [ladderRow()],
        lastSyncedAt: now.subtract(const Duration(minutes: 20)),
      )
      ..syncStatus = {
        'queued': false,
        'job_status': null,
        'last_synced_at': now
            .subtract(const Duration(minutes: 20))
            .toIso8601String(),
        'last_error': null,
      };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [todayRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: bundledFontTheme(),
          home: TodayScreen(now: () => now),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(AppButton, 'SYNC NOW'));
    await tester.pump();
    expect(find.text('QUEUED'), findsNWidgets(2));

    now = now.add(const Duration(seconds: 20));
    repository.syncStatus = {
      'queued': false,
      'job_status': null,
      'last_synced_at': now.toIso8601String(),
      'last_error': null,
    };
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(find.text('DONE'), findsOneWidget);
  });

  testWidgets('distinguishes a running sync and exposes sync errors', (
    tester,
  ) async {
    final runningRepository = FakeTodayRepository()
      ..snapshot = todaySnapshot(
        ladder: [ladderRow()],
        syncQueued: true,
        syncJobStatus: 'running',
      );
    await tester.pumpWidget(testApp(const TodayScreen(), runningRepository));
    await tester.pump();
    expect(find.text('RUNNING'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    final errorRepository = FakeTodayRepository()
      ..snapshot = todaySnapshot(
        ladder: [ladderRow()],
        lastError: 'handle_not_found',
      );
    await tester.pumpWidget(testApp(const TodayScreen(), errorRepository));
    await tester.pumpAndSettle();
    expect(find.text('ERROR: handle_not_found'), findsOneWidget);
  });

  testWidgets('shows generating while the ladder worker is pending', (
    tester,
  ) async {
    final repository = FakeTodayRepository()..snapshot = todaySnapshot();
    await tester.pumpWidget(testApp(const TodayScreen(), repository));
    await tester.pump();

    expect(find.text('GENERATING TODAY’S LADDER'), findsOneWidget);
    expect(repository.ladderRequests, 1);
  });

  testWidgets('shows stale sync data without hiding the ladder', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 12, 7, 12);
    final repository = FakeTodayRepository()
      ..snapshot = todaySnapshot(
        ladder: [ladderRow()],
        lastSyncedAt: now.subtract(const Duration(hours: 7)),
      );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [todayRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: bundledFontTheme(),
          home: TodayScreen(now: () => now),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('STALE · DATA OLDER THAN 6H'), findsOneWidget);
    expect(find.text('DAILY LADDER'), findsOneWidget);
  });

  testWidgets('times out ladder generation and allows a retry', (tester) async {
    var now = DateTime.utc(2026, 12, 7, 12);
    final repository = FakeTodayRepository()..snapshot = todaySnapshot();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [todayRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: bundledFontTheme(),
          home: TodayScreen(now: () => now),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('GENERATING TODAY’S LADDER'), findsOneWidget);

    now = now.add(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(find.text('WORKER HAS NOT RUN YET'), findsOneWidget);
    await tester.tap(find.text('RETRY GENERATION'));
    await tester.pump();
    expect(repository.ladderRequests, 2);
    expect(find.text('GENERATING TODAY’S LADDER'), findsOneWidget);
  });

  testWidgets(
    'reports a worker that did not run before the five-minute limit',
    (tester) async {
      var now = DateTime.utc(2026, 12, 7, 12);
      final repository = FakeTodayRepository()
        ..snapshot = todaySnapshot(ladder: [ladderRow()])
        ..syncStatus = {'queued': true, 'job_status': 'queued'};
      await tester.pumpWidget(
        ProviderScope(
          overrides: [todayRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            theme: bundledFontTheme(),
            home: TodayScreen(now: () => now),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(AppButton, 'SYNC NOW'));
      await tester.pump();
      expect(find.text('QUEUED'), findsNWidgets(2));

      now = now.add(const Duration(minutes: 5));
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(find.text('WORKER HAS NOT RUN YET'), findsOneWidget);
    },
  );

  testWidgets('shows retry for repository errors', (tester) async {
    final repository = FakeTodayRepository()..failLoad = true;
    await tester.pumpWidget(testApp(const TodayScreen(), repository));
    await tester.pumpAndSettle();
    expect(find.textContaining('COULD NOT LOAD TODAY'), findsOneWidget);
    expect(find.text('RETRY'), findsOneWidget);
  });

  testWidgets('goldens the new ladder card and radar empty state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: bundledFontTheme(),
        home: Scaffold(
          body: Center(child: TodayLadderCard(row: ladderRow(), primary: true)),
        ),
      ),
    );
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/today_ladder_card.png'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: bundledFontTheme(),
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(24),
            child: TodayWeaknessRadar(scores: []),
          ),
        ),
      ),
    );
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/today_radar_empty.png'),
    );
  });
}
