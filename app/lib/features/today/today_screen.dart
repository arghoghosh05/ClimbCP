import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../theme/app_theme.dart';
import '../../widgets/primitives.dart';

final todayRepositoryProvider = Provider<TodayRepository>(
  (ref) => SupabaseTodayRepository(),
);

enum SyncUiState {
  idle,
  syncedRecently,
  queued,
  running,
  done,
  error,
  workerNotRun,
}

class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key, this.now = DateTime.now});

  final DateTime Function() now;

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen>
    with WidgetsBindingObserver {
  DateTime get _now => widget.now();

  List<HandleRow> handles = [];
  HandleRow? selectedHandle;
  TodaySnapshot? snapshot;
  bool loading = true;
  String? error;
  String? syncError;
  SyncUiState syncState = SyncUiState.idle;
  bool ladderGenerating = false;
  bool ladderTimedOut = false;
  bool _pollingSync = false;
  bool _pollingLadder = false;
  DateTime? _syncStartedAt;
  DateTime? _ladderStartedAt;
  Timer? _syncTimer;
  Timer? _ladderTimer;
  Timer? _midnightTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadHandles());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncTimer?.cancel();
    _ladderTimer?.cancel();
    _midnightTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resume());
    }
  }

  Future<void> _resume() async {
    try {
      await ref.read(todayRepositoryProvider).touchLastSeen();
      await _loadHandles();
    } catch (exception) {
      if (mounted) {
        setState(() => error = 'COULD NOT REFRESH TODAY: $exception');
      }
    }
  }

  Future<void> _loadHandles() async {
    setState(() {
      loading = true;
      error = null;
      snapshot = null;
      ladderGenerating = false;
      ladderTimedOut = false;
      syncState = SyncUiState.idle;
    });
    _syncTimer?.cancel();
    _ladderTimer?.cancel();
    _midnightTimer?.cancel();
    try {
      final repository = ref.read(todayRepositoryProvider);
      handles = await repository.verifiedHandles();
      if (handles.isEmpty) {
        selectedHandle = null;
        return;
      }
      selectedHandle = handles.firstWhere(
        (handle) => handle.id == selectedHandle?.id,
        orElse: () => handles.first,
      );
      for (final handle in handles) {
        await repository.requestSync(handle.id);
      }
      await _activateHandle(selectedHandle!, requestSync: false);
    } catch (exception) {
      error = 'COULD NOT LOAD TODAY: $exception';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _selectHandle(HandleRow handle) async {
    if (handle.id == selectedHandle?.id) return;
    selectedHandle = handle;
    await _activateHandle(handle, requestSync: true);
  }

  Future<void> _activateHandle(
    HandleRow handle, {
    required bool requestSync,
  }) async {
    setState(() {
      loading = true;
      error = null;
      snapshot = null;
      ladderGenerating = false;
      ladderTimedOut = false;
      syncState = SyncUiState.idle;
    });
    _syncTimer?.cancel();
    _ladderTimer?.cancel();
    _midnightTimer?.cancel();
    try {
      final repository = ref.read(todayRepositoryProvider);
      if (requestSync) await repository.requestSync(handle.id);
      await repository.markTodayOpened(handle.id);
      final loaded = await repository.load(handle.id);
      if (!mounted) return;
      setState(() {
        snapshot = loaded;
        syncError = loaded.lastError;
        syncState = _initialSyncState(loaded);
      });
      _scheduleLocalMidnight(handle.id, loaded.nextLocalMidnight);
      if (loaded.syncQueued) _startSyncPolling(handle.id);
      if (loaded.ladder.isEmpty) {
        await repository.requestLadder(handle.id);
        if (!mounted) return;
        setState(() => ladderGenerating = true);
        _startLadderPolling(handle.id);
      }
    } catch (exception) {
      if (mounted) setState(() => error = 'COULD NOT LOAD TODAY: $exception');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  SyncUiState _initialSyncState(TodaySnapshot value) {
    if (value.syncQueued) {
      return value.syncJobStatus == 'running'
          ? SyncUiState.running
          : SyncUiState.queued;
    }
    if (value.lastError != null) return SyncUiState.error;
    final lastSyncedAt = value.lastSyncedAt;
    if (lastSyncedAt != null &&
        _now.difference(lastSyncedAt) < const Duration(minutes: 15)) {
      return SyncUiState.syncedRecently;
    }
    return SyncUiState.idle;
  }

  Future<void> _requestSync() async {
    final handle = selectedHandle;
    if (handle == null ||
        syncState == SyncUiState.syncedRecently ||
        syncState == SyncUiState.queued ||
        syncState == SyncUiState.running) {
      return;
    }
    setState(() {
      syncState = SyncUiState.queued;
      syncError = null;
    });
    _syncStartedAt = _now;
    try {
      await ref.read(todayRepositoryProvider).requestSync(handle.id);
      final status = await ref
          .read(todayRepositoryProvider)
          .getSyncStatus(handle.id);
      _updateSyncStatus(status);
      if (status['queued'] != true) await _reloadSnapshot(handle.id);
      if (syncState == SyncUiState.queued || syncState == SyncUiState.running) {
        _startSyncPolling(handle.id);
      }
    } catch (exception) {
      if (mounted) {
        setState(() {
          syncState = SyncUiState.error;
          syncError = '$exception';
        });
      }
    }
  }

  void _startSyncPolling(String handleId) {
    _syncStartedAt ??= _now;
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_pollSync(handleId)),
    );
  }

  Future<void> _pollSync(String handleId) async {
    if (_pollingSync) return;
    _pollingSync = true;
    try {
      final status = await ref
          .read(todayRepositoryProvider)
          .getSyncStatus(handleId);
      if (!mounted) return;
      _updateSyncStatus(status);
      if (status['queued'] != true) await _reloadSnapshot(handleId);
      final startedAt = _syncStartedAt ?? _now;
      if (syncState == SyncUiState.done ||
          syncState == SyncUiState.syncedRecently ||
          syncState == SyncUiState.error ||
          _now.difference(startedAt) >= const Duration(minutes: 5)) {
        _syncTimer?.cancel();
        if (syncState != SyncUiState.done && syncState != SyncUiState.error) {
          setState(() => syncState = SyncUiState.workerNotRun);
        }
      }
    } catch (exception) {
      if (mounted) {
        setState(() {
          syncState = SyncUiState.error;
          syncError = '$exception';
        });
      }
      _syncTimer?.cancel();
    } finally {
      _pollingSync = false;
    }
  }

  void _updateSyncStatus(Map<String, dynamic> status) {
    final queued = status['queued'] == true;
    final jobStatus = status['job_status'] as String?;
    final lastError = status['last_error'] as String?;
    final rawSyncedAt = status['last_synced_at'] as String?;
    final lastSyncedAt = DateTime.tryParse(rawSyncedAt ?? '');
    final startedAt = _syncStartedAt;
    setState(() {
      syncError = lastError;
      if (queued) {
        syncState = jobStatus == 'running'
            ? SyncUiState.running
            : SyncUiState.queued;
      } else if (lastError != null) {
        syncState = SyncUiState.error;
      } else if (startedAt != null &&
          lastSyncedAt != null &&
          lastSyncedAt.isAfter(startedAt)) {
        syncState = SyncUiState.done;
      } else if (lastSyncedAt != null &&
          _now.difference(lastSyncedAt) < const Duration(minutes: 15)) {
        syncState = SyncUiState.syncedRecently;
      }
      final current = snapshot;
      if (current != null) {
        snapshot = TodaySnapshot(
          localDate: current.localDate,
          timeZone: current.timeZone,
          solvedToday: current.solvedToday,
          streak: current.streak,
          streakLongest: current.streakLongest,
          ladderSolved: current.ladderSolved,
          ladderTotal: current.ladderTotal,
          nextLocalMidnight: current.nextLocalMidnight,
          lastSyncedAt: lastSyncedAt,
          lastError: lastError,
          syncQueued: queued,
          syncJobStatus: jobStatus,
          ladderMode: current.ladderMode,
          ladder: current.ladder,
          tagScores: current.tagScores,
          unexploredTags: current.unexploredTags,
          timeToAcSeconds: current.timeToAcSeconds,
        );
      }
    });
  }

  Future<void> _reloadSnapshot(String handleId) async {
    final loaded = await ref.read(todayRepositoryProvider).load(handleId);
    if (!mounted) return;
    setState(() {
      snapshot = loaded;
      syncError = loaded.lastError;
    });
    _scheduleLocalMidnight(handleId, loaded.nextLocalMidnight);
  }

  Future<void> _refreshToday() async {
    final handle = selectedHandle;
    if (handle == null) return;
    try {
      await _reloadSnapshot(handle.id);
      if (snapshot?.ladder.isEmpty == true) {
        await ref.read(todayRepositoryProvider).requestLadder(handle.id);
        if (mounted) {
          setState(() {
            ladderGenerating = true;
            ladderTimedOut = false;
          });
          _startLadderPolling(handle.id);
        }
      }
    } catch (exception) {
      if (mounted) {
        setState(() => error = 'COULD NOT REFRESH TODAY: $exception');
      }
    }
  }

  void _scheduleLocalMidnight(String handleId, DateTime? nextMidnight) {
    _midnightTimer?.cancel();
    if (nextMidnight == null) return;
    final remaining = nextMidnight.difference(_now);
    _midnightTimer = Timer(
      remaining.isNegative ? const Duration(seconds: 1) : remaining,
      () => unawaited(_onLocalMidnight(handleId)),
    );
  }

  Future<void> _onLocalMidnight(String handleId) async {
    if (!mounted || selectedHandle?.id != handleId) return;
    try {
      final repository = ref.read(todayRepositoryProvider);
      await repository.markTodayOpened(handleId);
      await repository.requestLadder(handleId);
      final loaded = await repository.load(handleId);
      if (!mounted || selectedHandle?.id != handleId) return;
      setState(() {
        snapshot = loaded;
        ladderGenerating = loaded.ladder.isEmpty;
        ladderTimedOut = false;
      });
      _scheduleLocalMidnight(handleId, loaded.nextLocalMidnight);
      if (loaded.ladder.isEmpty) _startLadderPolling(handleId);
    } catch (exception) {
      if (mounted) {
        setState(() => error = 'COULD NOT REFRESH TODAY: $exception');
      }
    }
  }

  void _startLadderPolling(String handleId) {
    _ladderStartedAt = _now;
    _ladderTimer?.cancel();
    _ladderTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_pollLadder(handleId)),
    );
  }

  Future<void> _pollLadder(String handleId) async {
    if (_pollingLadder) return;
    _pollingLadder = true;
    try {
      final loaded = await ref.read(todayRepositoryProvider).load(handleId);
      if (!mounted) return;
      if (loaded.ladder.isNotEmpty) {
        setState(() {
          snapshot = loaded;
          ladderGenerating = false;
          ladderTimedOut = false;
        });
        _ladderTimer?.cancel();
      } else if (_now.difference(_ladderStartedAt!) >=
          const Duration(minutes: 5)) {
        setState(() {
          snapshot = loaded;
          ladderGenerating = false;
          ladderTimedOut = true;
        });
        _ladderTimer?.cancel();
      }
    } catch (exception) {
      if (mounted) {
        setState(() {
          error = 'COULD NOT LOAD LADDER: $exception';
          ladderGenerating = false;
        });
      }
      _ladderTimer?.cancel();
    } finally {
      _pollingLadder = false;
    }
  }

  Future<void> _retryLadder() async {
    final handle = selectedHandle;
    if (handle == null) return;
    try {
      await ref.read(todayRepositoryProvider).requestLadder(handle.id);
      setState(() {
        ladderTimedOut = false;
        ladderGenerating = true;
      });
      _startLadderPolling(handle.id);
    } catch (exception) {
      setState(() => error = 'COULD NOT GENERATE LADDER: $exception');
    }
  }

  String _syncLabel() => switch (syncState) {
    SyncUiState.syncedRecently => 'SYNCED RECENTLY',
    SyncUiState.queued => 'QUEUED',
    SyncUiState.running => 'RUNNING',
    SyncUiState.done => 'DONE',
    SyncUiState.error => 'ERROR${syncError == null ? '' : ': $syncError'}',
    SyncUiState.workerNotRun => 'WORKER HAS NOT RUN YET',
    SyncUiState.idle => 'SYNC NOW',
  };

  String _lastSyncLabel(DateTime? value) {
    if (value == null) return 'LAST SYNC: NEVER';
    final age = _now.difference(value);
    if (age.inMinutes < 1) return 'LAST SYNC: JUST NOW';
    if (age.inHours < 1) return 'LAST SYNC: ${age.inMinutes}M AGO';
    if (age.inDays < 1) return 'LAST SYNC: ${age.inHours}H AGO';
    return 'LAST SYNC: ${age.inDays}D AGO';
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return RefreshIndicator(
        onRefresh: _refreshToday,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: const [
            Text('TODAY'),
            SizedBox(height: 16),
            AppCard(
              child: SizedBox(
                height: 72,
                child: Center(child: Text('LOADING')),
              ),
            ),
            SizedBox(height: 12),
            AppCard(child: SizedBox(height: 160)),
          ],
        ),
      );
    }
    if (error != null) {
      return _ErrorPanel(
        title: 'TODAY',
        message: error!,
        onRetry: _loadHandles,
      );
    }
    if (handles.isEmpty) {
      return _LockedToday();
    }
    final data = snapshot;
    if (data == null) {
      return _ErrorPanel(
        title: 'TODAY',
        message: 'TODAY DATA IS UNAVAILABLE.',
        onRetry: _loadHandles,
      );
    }
    final pendingSlots = data.ladder
        .where((row) => row.status == 'pending')
        .map((row) => row.slot)
        .toList();
    final firstPendingSlot = pendingSlots.isEmpty ? null : pendingSlots.first;
    final stale =
        data.lastSyncedAt != null &&
        _now.difference(data.lastSyncedAt!) > const Duration(hours: 6);

    return RefreshIndicator(
      onRefresh: _refreshToday,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          Text('TODAY', style: Theme.of(context).textTheme.headlineLarge),
          if (handles.length > 1) ...[
            const SizedBox(height: 12),
            DropdownButton<String>(
              value: selectedHandle!.id,
              isExpanded: true,
              dropdownColor: AppColors.surface,
              items: handles
                  .map(
                    (handle) => DropdownMenuItem(
                      value: handle.id,
                      child: Text(
                        '${handle.platform.toUpperCase()} · ${handle.handle}',
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (id) {
                final matches = handles.where((item) => item.id == id);
                if (matches.isNotEmpty) unawaited(_selectHandle(matches.first));
              },
            ),
          ],
          const SizedBox(height: 16),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    AppChip(label: 'STREAK ${data.streak}', active: true),
                    AppChip(
                      label: 'LADDER ${data.ladderSolved}/${data.ladderTotal}',
                    ),
                    Text(
                      'SOLVED TODAY: ${data.solvedToday}',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(_lastSyncLabel(data.lastSyncedAt)),
                if (stale) ...[
                  const SizedBox(height: 8),
                  const AppChip(label: 'STALE · DATA OLDER THAN 6H'),
                ],
                const SizedBox(height: 12),
                AppButton(
                  label:
                      syncState == SyncUiState.idle ||
                          syncState == SyncUiState.done ||
                          syncState == SyncUiState.error ||
                          syncState == SyncUiState.workerNotRun
                      ? 'SYNC NOW'
                      : _syncLabel(),
                  onPressed:
                      syncState == SyncUiState.syncedRecently ||
                          syncState == SyncUiState.queued ||
                          syncState == SyncUiState.running
                      ? null
                      : _requestSync,
                ),
                const SizedBox(height: 6),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _syncLabel(),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: syncState == SyncUiState.error
                          ? AppColors.wa
                          : AppColors.fog,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (data.ladderMode == 'eased') ...[
            const SizedBox(height: 12),
            const AppCard(child: Text('RECALIBRATED −100 FOR 48H')),
          ],
          const SizedBox(height: 24),
          Text(
            'DAILY LADDER',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          if (data.ladder.isEmpty && ladderGenerating)
            const AppCard(child: Text('GENERATING TODAY’S LADDER'))
          else if (data.ladder.isEmpty && ladderTimedOut)
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('WORKER HAS NOT RUN YET'),
                  const SizedBox(height: 8),
                  AppButton(label: 'RETRY GENERATION', onPressed: _retryLadder),
                ],
              ),
            )
          else if (data.ladder.isEmpty)
            const AppCard(child: Text('NO LADDER DATA'))
          else
            ...data.ladder.map(
              (row) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TodayLadderCard(
                  row: row,
                  primary: row.slot == firstPendingSlot,
                  onCheckNow: row.status == 'pending' ? _requestSync : null,
                ),
              ),
            ),
          if (data.ladder.length == 3 && data.ladderSolved == 3) ...[
            const SizedBox(height: 4),
            const AppCard(child: Text('LADDER COMPLETE')),
          ],
          const SizedBox(height: 12),
          TodayWeaknessRadar(
            scores: data.tagScores,
            onTagTap: (tag) => _showTagDetails(context, tag),
          ),
          const SizedBox(height: 12),
          _UnexploredTags(tags: data.unexploredTags),
          const SizedBox(height: 12),
          _VerdictBreakdown(scores: data.tagScores),
          const SizedBox(height: 12),
          _TimeToAcChart(seconds: data.timeToAcSeconds),
        ],
      ),
    );
  }

  void _showTagDetails(BuildContext context, TodayTagScore tag) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tag.tag.toUpperCase(),
              style: Theme.of(context).textTheme.headlineLarge,
            ),
            const SizedBox(height: 12),
            Text(
              'ATTEMPTS ${tag.attempts} · AC ${(100 * (tag.acRate ?? 0)).round()}%',
            ),
            Text(
              'WA ${tag.wa} · TLE ${tag.tle} · MLE ${tag.mle} · RE ${tag.re}',
            ),
          ],
        ),
      ),
    );
  }
}

class _LockedToday extends StatelessWidget {
  const _LockedToday();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('TODAY', style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 16),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'VERIFY A HANDLE',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'VERIFY A HANDLE TO UNLOCK YOUR DAILY LADDER AND ANALYTICS.',
                ),
                const SizedBox(height: 16),
                AppButton(
                  label: 'VERIFY A HANDLE',
                  onPressed: () => context.go('/profile'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({
    required this.title,
    required this.message,
    required this.onRetry,
  });

  final String title;
  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 16),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(message, style: const TextStyle(color: AppColors.wa)),
                const SizedBox(height: 12),
                AppButton(label: 'RETRY', onPressed: onRetry),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TodayLadderCard extends StatelessWidget {
  const TodayLadderCard({
    super.key,
    required this.row,
    required this.primary,
    this.onOpen,
    this.onCheckNow,
  });

  final TodayLadderRow row;
  final bool primary;
  final VoidCallback? onOpen;
  final Future<void> Function()? onCheckNow;

  @override
  Widget build(BuildContext context) {
    final slotName = switch (row.slot) {
      1 => 'WARM-UP',
      2 => 'CORE',
      _ => 'STRETCH',
    };
    final problemKey = row.problemKey;
    final match = problemKey == null
        ? null
        : RegExp(r'^(\d+)([A-Za-z]\d*)$').firstMatch(problemKey);
    final enabled = match != null;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('SLOT ${row.slot} · $slotName')),
              AppBadge(
                label: row.status == 'solved' ? 'AC' : row.status.toUpperCase(),
                color: row.status == 'solved' ? AppColors.aqua : AppColors.fog,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (row.status == 'unavailable' || problemKey == null)
            Text(
              'NO MATCH TODAY',
              style: Theme.of(context).textTheme.headlineSmall,
            )
          else ...[
            Text(
              '${row.problemIndex ?? problemKey} · ${row.rating == null ? 'RATING -' : 'RATING ${row.rating}'}',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            if (row.problemName != null) ...[
              const SizedBox(height: 4),
              Text(row.problemName!),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (row.targetTag != null)
                  AppChip(label: row.targetTag!.toUpperCase(), active: true),
                if (row.tag2 != null) AppChip(label: row.tag2!.toUpperCase()),
              ],
            ),
            if (row.justification != null) ...[
              const SizedBox(height: 10),
              Text(row.justification!),
              const SizedBox(height: 4),
              Text(
                row.justificationSource == 'ai' ? 'AI' : 'TPL',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
            if (row.status == 'solved' && row.solvedAtLocal != null) ...[
              const SizedBox(height: 6),
              Text('SOLVED AT ${row.solvedAtLocal}'),
            ],
            if (row.status == 'pending' && onCheckNow != null) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => unawaited(onCheckNow!()),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.aqua,
                  side: const BorderSide(color: AppColors.aqua),
                ),
                child: const Text('I SOLVED IT, CHECK NOW'),
              ),
            ],
            const SizedBox(height: 12),
            Semantics(
              button: true,
              label: 'Open Codeforces problem $problemKey',
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: primary
                    ? AppButton(
                        label: 'OPEN PROBLEM',
                        onPressed: enabled ? () => _open(context, match) : null,
                      )
                    : OutlinedButton(
                        onPressed: enabled ? () => _open(context, match) : null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.aqua,
                          side: const BorderSide(color: AppColors.aqua),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text('OPEN PROBLEM'),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, RegExpMatch match) async {
    if (onOpen != null) {
      onOpen!();
      return;
    }
    final uri = Uri.https(
      'codeforces.com',
      '/problemset/problem/${match.group(1)}/${match.group(2)}',
    );
    final opened = await launchUrl(uri);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.surface,
          content: Text('COULD NOT OPEN PROBLEM'),
        ),
      );
    }
  }
}

class TodayWeaknessRadar extends StatelessWidget {
  const TodayWeaknessRadar({super.key, required this.scores, this.onTagTap});

  final List<TodayTagScore> scores;
  final ValueChanged<TodayTagScore>? onTagTap;

  @override
  Widget build(BuildContext context) {
    final scored =
        scores
            .where(
              (score) => score.status == 'scored' && score.weakness != null,
            )
            .toList()
          ..sort((a, b) => b.weakness!.compareTo(a.weakness!));
    if (scored.length < 3) {
      return AppCard(
        child: Semantics(
          label: 'Weakness radar empty: need three scored tags',
          child: SizedBox(
            height: 160,
            child: Center(child: Text('NEED 3 SCORED TAGS')),
          ),
        ),
      );
    }

    final axes = _radarAxes(scored);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'WEAKNESS RADAR',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Semantics(
            label:
                'Weakness radar. ${axes.map((item) => '${item.tag} mastery ${(100 - item.weakness!).round()}').join(', ')}',
            child: SizedBox(
              height: 280,
              child: RadarChart(
                RadarChartData(
                  dataSets: [
                    RadarDataSet(
                      dataEntries: axes
                          .map(
                            (item) => RadarEntry(
                              value: (100 - item.weakness!)
                                  .clamp(0, 100)
                                  .toDouble(),
                            ),
                          )
                          .toList(),
                      fillColor: AppColors.aquaFill,
                      borderColor: AppColors.aqua,
                      borderWidth: 2,
                      entryRadius: 3,
                    ),
                  ],
                  tickCount: 3,
                  radarBorderData: const BorderSide(color: AppColors.fog),
                  tickBorderData: BorderSide(
                    color: AppColors.fog.withValues(alpha: 0.4),
                  ),
                  gridBorderData: BorderSide(
                    color: AppColors.fog.withValues(alpha: 0.4),
                  ),
                  titleTextStyle: Theme.of(context).textTheme.labelSmall,
                  getTitle: (index, angle) =>
                      RadarChartTitle(text: axes[index].tag, angle: angle),
                  radarTouchData: RadarTouchData(
                    touchCallback: (event, response) {
                      final index =
                          response?.touchedSpot?.touchedRadarEntryIndex;
                      if (event is FlTapUpEvent &&
                          index != null &&
                          index >= 0 &&
                          index < axes.length) {
                        onTagTap?.call(axes[index]);
                      }
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<TodayTagScore> _radarAxes(List<TodayTagScore> scored) {
    if (scored.length <= 8) return scored;
    final selected = <TodayTagScore>[];
    for (final score in [...scored.take(4), ...scored.reversed.take(4)]) {
      if (!selected.any((item) => item.tag == score.tag)) selected.add(score);
    }
    return selected;
  }
}

class _UnexploredTags extends StatelessWidget {
  const _UnexploredTags({required this.tags});
  final List<String> tags;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('UNEXPLORED', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          if (tags.isEmpty)
            const Text('NO UNEXPLORED TAGS')
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: tags
                  .map((tag) => _DashedTag(label: tag.toUpperCase()))
                  .toList(),
            ),
        ],
      ),
    );
  }
}

class _DashedTag extends StatelessWidget {
  const _DashedTag({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedBorderPainter(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(label, style: Theme.of(context).textTheme.labelSmall),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.fog
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    const dash = 4.0;
    const gap = 3.0;
    for (var x = 0.0; x < size.width; x += dash + gap) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(math.min(x + dash, size.width), 0),
        paint,
      );
      canvas.drawLine(
        Offset(x, size.height),
        Offset(math.min(x + dash, size.width), size.height),
        paint,
      );
    }
    for (var y = 0.0; y < size.height; y += dash + gap) {
      canvas.drawLine(
        Offset(0, y),
        Offset(0, math.min(y + dash, size.height)),
        paint,
      );
      canvas.drawLine(
        Offset(size.width, y),
        Offset(size.width, math.min(y + dash, size.height)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) => false;
}

class _VerdictBreakdown extends StatelessWidget {
  const _VerdictBreakdown({required this.scores});
  final List<TodayTagScore> scores;

  @override
  Widget build(BuildContext context) {
    final weak = scores.where((score) => score.status == 'scored').toList()
      ..sort((a, b) => (b.weakness ?? 0).compareTo(a.weakness ?? 0));
    final top = weak.take(5).toList();
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'VERDICT BREAKDOWN',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (top.isEmpty)
            const Text('NO SCORED TAGS')
          else
            ...top.map((score) {
              final counts = [score.wa, score.tle, score.mle + score.re];
              final total = counts.fold<int>(0, (sum, value) => sum + value);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  label:
                      '${score.tag}: WA ${score.wa}, TLE ${score.tle}, MLE and RE ${score.mle + score.re}',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(score.tag.toUpperCase()),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: SizedBox(
                          height: 12,
                          child: Row(
                            children: total == 0
                                ? [
                                    const Expanded(
                                      child: ColoredBox(
                                        color: AppColors.border,
                                      ),
                                    ),
                                  ]
                                : [
                                    if (score.wa > 0)
                                      Expanded(
                                        flex: score.wa,
                                        child: const ColoredBox(
                                          color: AppColors.wa,
                                        ),
                                      ),
                                    if (score.tle > 0)
                                      Expanded(
                                        flex: score.tle,
                                        child: const ColoredBox(
                                          color: AppColors.tle,
                                        ),
                                      ),
                                    if (score.mle + score.re > 0)
                                      Expanded(
                                        flex: score.mle + score.re,
                                        child: const ColoredBox(
                                          color: AppColors.mleRe,
                                        ),
                                      ),
                                  ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'WA ${score.wa} · TLE ${score.tle} · MLE/RE ${score.mle + score.re}',
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _TimeToAcChart extends StatelessWidget {
  const _TimeToAcChart({required this.seconds});
  final List<int> seconds;

  static const _labels = ['<5M', '5–15M', '15–30M', '30–60M', '1–2H', '>2H'];

  @override
  Widget build(BuildContext context) {
    final buckets = List<int>.filled(6, 0);
    for (final value in seconds) {
      final index = switch (value) {
        < 300 => 0,
        < 900 => 1,
        < 1800 => 2,
        < 3600 => 3,
        < 7200 => 4,
        _ => 5,
      };
      buckets[index]++;
    }
    final sorted = [...seconds]..sort();
    final median = sorted.isEmpty
        ? null
        : sorted.length.isOdd
        ? sorted[sorted.length ~/ 2]
        : ((sorted[sorted.length ~/ 2 - 1] + sorted[sorted.length ~/ 2]) / 2)
              .round();
    final maxValue = buckets
        .fold<int>(0, (maximum, value) => maximum > value ? maximum : value)
        .toDouble();

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('TIME TO AC', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(
            median == null ? 'MEDIAN —' : 'MEDIAN ${_formatDuration(median)}',
          ),
          const SizedBox(height: 8),
          Semantics(
            label:
                'Time to AC histogram: ${_labels.asMap().entries.map((entry) => '${entry.value} ${buckets[entry.key]}').join(', ')}',
            child: SizedBox(
              height: 220,
              child: seconds.isEmpty
                  ? const Center(child: Text('NO FIRST-AC DATA'))
                  : BarChart(
                      BarChartData(
                        maxY: maxValue == 0 ? 1 : maxValue + 1,
                        barGroups: buckets.asMap().entries.map((entry) {
                          return BarChartGroupData(
                            x: entry.key,
                            barRods: [
                              BarChartRodData(
                                toY: entry.value.toDouble(),
                                color: AppColors.aqua,
                                width: 18,
                              ),
                            ],
                          );
                        }).toList(),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          leftTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              getTitlesWidget: (value, meta) {
                                final index = value.toInt();
                                if (index < 0 || index >= _labels.length) {
                                  return const SizedBox.shrink();
                                }
                                return Text(
                                  _labels[index],
                                  style: Theme.of(context).textTheme.labelSmall,
                                );
                              },
                            ),
                          ),
                        ),
                        gridData: FlGridData(
                          show: true,
                          getDrawingHorizontalLine: (_) => FlLine(
                            color: AppColors.fog.withValues(alpha: 0.4),
                            strokeWidth: 1,
                          ),
                        ),
                        borderData: FlBorderData(show: false),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(int seconds) {
    if (seconds < 60) return '${seconds}S';
    if (seconds < 3600) return '${seconds ~/ 60}M';
    final minutes = seconds ~/ 60;
    return '${minutes ~/ 60}H ${minutes % 60}M';
  }
}
