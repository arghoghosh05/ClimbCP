import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/primitives.dart';
import '../profile/profile_screen.dart';
import '../lookup/lookup_screen.dart';
import 'stats_dedup.dart';

class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen>
    with WidgetsBindingObserver {
  bool loading = true;
  String? error;
  List<HandleRow> handles = [];
  final lookupValues = <String, LookupResult>{};
  final solvedKeys = <String, List<String>>{};
  final syncStatuses = <String, Map<String, dynamic>>{};
  int streak = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      Supabase.instance.client.rpc('touch_last_seen');
      load();
    }
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final handleRepo = ref.read(handleRepositoryProvider);
      handles = await handleRepo.listHandles();
      for (final handle in handles) {
        if (handle.status == 'verified') {
          await handleRepo.requestSync(handle.id);
          final solves = await Supabase.instance.client
              .from('solves')
              .select('problem_key, first_ac_at')
              .eq('handle_id', handle.id);
          final solveRows = (solves as List<dynamic>)
              .cast<Map<String, dynamic>>();
          final solvedProblemKeys = solveRows
              .where((row) => row['first_ac_at'] != null)
              .map((row) => row['problem_key'] as String)
              .toSet()
              .toList();
          final problemRows = solvedProblemKeys.isEmpty
              ? <dynamic>[]
              : await Supabase.instance.client
                    .from('problems')
                    .select('problem_key, canonical_key')
                    .eq('platform', handle.platform)
                    .inFilter('problem_key', solvedProblemKeys);
          final canonicalKeysByProblem = <String, String>{
            for (final row in problemRows)
              (row as Map<String, dynamic>)['problem_key'] as String:
                  row['canonical_key'] as String,
          };
          solvedKeys[handle.id] = solvedCanonicalKeys(
            solveRows,
            canonicalKeysByProblem,
          );
          final streakRow = await Supabase.instance.client
              .from('streaks')
              .select('current')
              .eq('user_id', Supabase.instance.client.auth.currentUser!.id)
              .maybeSingle();
          if (streakRow != null) streak = streakRow['current'] as int;
          syncStatuses[handle.id] = await handleRepo.getSyncStatus(handle.id);
        }
        final lookup = await ref
            .read(lookupRepositoryProvider)
            .lookup(handle.handle);
        lookupValues[handle.id] = lookup;
      }
    } catch (_) {
      error = 'PARTIAL RESULTS / RETRY';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: const [
          Text('STATS'),
          SizedBox(height: 16),
          AppCard(child: Text('LOADING SKELETONS')),
        ],
      );
    }
    if (handles.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('STATS', style: Theme.of(context).textTheme.headlineLarge),
            const SizedBox(height: 16),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('ADD A HANDLE'),
                  const SizedBox(height: 12),
                  AppButton(label: 'ADD A HANDLE', onPressed: () {}),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final platformKeys = handles.map((handle) {
      if (handle.status == 'verified') {
        return solvedKeys[handle.id] ?? <String>[];
      }
      final lookup = lookupValues[handle.id];
      return lookup?.solvedCount == null
          ? <String>[]
          : List<String>.generate(
              lookup!.solvedCount!,
              (index) => '${handle.handle}:$index',
            );
    }).toList();
    final totals = deduplicateSolvedTotals(platformKeys);
    final rawCount = totals.rawCount;
    final dedupCount = totals.deduplicatedCount;
    var stale = false;
    for (final status in syncStatuses.values) {
      final raw = status['last_synced_at'] as String?;
      if (raw == null) continue;
      final synced = DateTime.tryParse(raw);
      if (synced != null &&
          DateTime.now().difference(synced) > const Duration(hours: 6)) {
        stale = true;
      }
    }
    final ratingValues = lookupValues.values
        .where((item) => item.rating != null)
        .map((item) => item.rating!)
        .toList();
    final maxValues = lookupValues.values
        .where((item) => item.maxRating != null)
        .map((item) => item.maxRating!)
        .toList();
    final rating = ratingValues.isEmpty
        ? null
        : ratingValues.reduce((a, b) => a > b ? a : b);
    final maxRating = maxValues.isEmpty
        ? null
        : maxValues.reduce((a, b) => a > b ? a : b);

    final allTags = <String, int>{};
    for (final lookup in lookupValues.values) {
      for (final item in lookup.tagDistribution) {
        final tag = item['tag'] as String;
        allTags[tag] = (allTags[tag] ?? 0) + (item['solved'] as num).toInt();
      }
    }
    final topTags = allTags.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top8 = topTags.take(8).toList();

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('STATS', style: Theme.of(context).textTheme.headlineLarge),
        if (error != null) ...[
          const SizedBox(height: 8),
          Text(
            error!,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: AppColors.wa),
          ),
        ],
        if (stale) ...[
          const SizedBox(height: 8),
          const AppChip(label: 'STALE · DATA OLDER THAN 6H'),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _Kpi(label: 'TOTAL SOLVED', value: '$dedupCount'),
            ),
            Expanded(
              child: _Kpi(label: 'STREAK', value: '$streak'),
            ),
            Expanded(
              child: _Kpi(
                label: 'RATING',
                value: '${rating ?? '-'}',
                caption: 'MAX ${maxRating ?? '-'}',
              ),
            ),
          ],
        ),
        if (rawCount != dedupCount)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('RAW $rawCount · DEDUP $dedupCount'),
          ),
        const SizedBox(height: 16),
        ...handles.map(
          (handle) => AppCard(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(handle.platform.toUpperCase()),
                      Text(handle.handle),
                    ],
                  ),
                ),
                AppChip(
                  label: handle.status.toUpperCase(),
                  active: handle.status == 'verified',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _RatingChart(lookups: lookupValues.values.toList()),
        const SizedBox(height: 16),
        AppCard(
          child: SizedBox(
            height: 260,
            child: top8.isEmpty
                ? const Center(child: Text('NO TAG DATA'))
                : BarChart(
                    BarChartData(
                      barGroups: top8
                          .asMap()
                          .entries
                          .map(
                            (entry) => BarChartGroupData(
                              x: entry.key,
                              barRods: [
                                BarChartRodData(
                                  toY: entry.value.value.toDouble(),
                                  color: AppColors.aqua,
                                  width: 16,
                                ),
                              ],
                            ),
                          )
                          .toList(),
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
                              if (index < 0 || index >= top8.length) {
                                return const SizedBox();
                              }
                              return Text(
                                top8[index].key,
                                style: Theme.of(context).textTheme.labelSmall,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({required this.label, required this.value, this.caption});
  final String label;
  final String value;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Text(value, style: Theme.of(context).textTheme.displayLarge),
          Text(label),
          if (caption != null) Text(caption!),
        ],
      ),
    );
  }
}

class _RatingChart extends StatelessWidget {
  const _RatingChart({required this.lookups});
  final List<LookupResult> lookups;

  @override
  Widget build(BuildContext context) {
    final points = <FlSpot>[];
    for (final lookup in lookups) {
      for (var i = 0; i < lookup.ratingHistory.length; i++) {
        points.add(
          FlSpot(
            points.length.toDouble(),
            (lookup.ratingHistory[i]['rating'] as num).toDouble(),
          ),
        );
      }
    }
    return AppCard(
      child: SizedBox(
        height: 220,
        child: LineChart(
          LineChartData(
            lineBarsData: [
              LineChartBarData(
                spots: points.isEmpty ? const [FlSpot(0, 0)] : points,
                color: AppColors.aqua,
                barWidth: 2,
                dotData: const FlDotData(show: false),
                belowBarData: BarAreaData(
                  show: true,
                  color: AppColors.aquaFill,
                ),
              ),
            ],
            gridData: FlGridData(
              show: true,
              getDrawingHorizontalLine: (_) =>
                  const FlLine(color: AppColors.fog, strokeWidth: 1),
            ),
          ),
        ),
      ),
    );
  }
}
