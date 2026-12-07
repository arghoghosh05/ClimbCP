import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../theme/app_theme.dart';
import '../../widgets/primitives.dart';

final lookupRepositoryProvider = Provider<LookupRepository>((ref) => SupabaseLookupRepository());

class LookupScreen extends ConsumerStatefulWidget {
  const LookupScreen({super.key});

  @override
  ConsumerState<LookupScreen> createState() => _LookupScreenState();
}

class _LookupScreenState extends ConsumerState<LookupScreen> {
  final controller = TextEditingController();
  LookupResult? result;
  List<String> recent = [];
  bool loading = false;
  String? error;

  @override
  void initState() {
    super.initState();
    ref.read(lookupRepositoryProvider).recentSearches().then((value) {
      if (mounted) setState(() => recent = value);
    });
  }

  Future<void> lookup([String? preset]) async {
    final handle = (preset ?? controller.text).trim();
    if (!RegExp(r'^[A-Za-z0-9_.-]{3,24}$').hasMatch(handle)) {
      setState(() => error = 'INVALID HANDLE.');
      return;
    }
    setState(() { loading = true; error = null; result = null; });
    try {
      final value = await ref.read(lookupRepositoryProvider).lookup(handle);
      await ref.read(lookupRepositoryProvider).rememberSearch(handle);
      recent = await ref.read(lookupRepositoryProvider).recentSearches();
      setState(() => result = value);
    } catch (_) {
      setState(() => error = 'LOOKUP FAILED.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('LOOKUP', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 16),
        TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'CODEFORCES HANDLE',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => lookup(),
        ),
        const SizedBox(height: 8),
        AppButton(label: 'LOOKUP', onPressed: () => lookup(), loading: loading),
        if (recent.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: recent.map((handle) => ActionChip(
              label: Text(handle),
              onPressed: () => lookup(handle),
              backgroundColor: AppColors.surface,
            )).toList(),
          ),
        ],
        const SizedBox(height: 16),
        if (loading) const AppCard(child: Text('FETCHING PROFILE 1/3')),
        if (error != null) Text(error!, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.wa)),
        if (result != null) _LookupResultView(result: result!),
      ],
    );
  }
}

class _LookupResultView extends StatelessWidget {
  const _LookupResultView({required this.result});
  final LookupResult result;

  @override
  Widget build(BuildContext context) {
    if (result.status == 'not_found') {
      return const AppCard(child: Text('HANDLE NOT FOUND.'));
    }
    if (result.status == 'busy') {
      return AppCard(child: Text('CF IS BUSY. RETRY IN ${result.retryAfterS ?? 10}S'));
    }
    if (result.status != 'ok') {
      return const AppCard(child: Text('LOOKUP FAILED.'));
    }
    final tags = result.tagDistribution.take(8).toList();
    final points = result.ratingHistory
        .asMap()
        .entries
        .map((entry) => FlSpot(entry.key.toDouble(), (entry.value['rating'] as num).toDouble()))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (result.cached)
          AppChip(label: 'CACHED ${result.age ~/ 60}M', active: true),
        const SizedBox(height: 8),
        Text(result.handle ?? '', style: Theme.of(context).textTheme.headlineLarge),
        if (result.rank != null) Text(result.rank!.toUpperCase()),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: _Kpi(label: 'RATING', value: '${result.rating ?? '-'}')),
            Expanded(child: _Kpi(label: 'MAX', value: '${result.maxRating ?? '-'}')),
            Expanded(child: _Kpi(label: 'SOLVED', value: '${result.solvedCount ?? '-'}')),
          ],
        ),
        const SizedBox(height: 16),
        AppCard(
          child: SizedBox(
            height: 220,
            child: Semantics(
              label: 'Rating history line chart',
              child: LineChart(LineChartData(
                lineBarsData: [
                  LineChartBarData(
                    spots: points.isEmpty ? const [FlSpot(0, 0)] : points,
                    isCurved: true,
                    color: AppColors.aqua,
                    barWidth: 2,
                    dotData: const FlDotData(show: false),
                    belowBarData: BarAreaData(show: true, color: AppColors.aquaFill),
                  ),
                ],
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 44,
                      getTitlesWidget: (value, meta) => Text('${value.toInt()}',
                          style: Theme.of(context).textTheme.labelSmall),
                    ),
                  ),
                ),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) => const FlLine(color: AppColors.fog, strokeWidth: 1),
                ),
              )),
            ),
          ),
        ),
        const SizedBox(height: 16),
        AppCard(
          child: SizedBox(
            height: 260,
            child: Semantics(
              label: 'Top tag distribution bar chart',
              child: BarChart(BarChartData(
                maxY: tags.isEmpty ? 1 : tags.map((e) => (e['solved'] as num).toDouble()).reduce((a, b) => a > b ? a : b) + 1,
                barGroups: tags.asMap().entries.map((entry) => BarChartGroupData(
                  x: entry.key,
                  barRods: [BarChartRodData(
                    toY: (entry.value['solved'] as num).toDouble(),
                    color: AppColors.aqua,
                    width: 16,
                  )],
                )).toList(),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 32,
                      getTitlesWidget: (value, meta) => Text('${value.toInt()}',
                          style: Theme.of(context).textTheme.labelSmall),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (value, meta) {
                        final index = value.toInt();
                        if (index < 0 || index >= tags.length) return const SizedBox();
                        final tag = tags[index]['tag'] as String;
                        return Text(tag, style: Theme.of(context).textTheme.labelSmall);
                      },
                    ),
                  ),
                ),
                gridData: const FlGridData(show: false),
              )),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border, style: BorderStyle.solid),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('FULL ANALYTICS · LOCKED', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              const Text('MISTAKE PATTERNS, DAILY LADDER AND COACH NOTES ARE FOR THE VERIFIED OWNER ONLY.'),
              const SizedBox(height: 12),
              const AppChip(label: 'IS THIS YOU? ADD IT IN PROFILE'),
            ],
          ),
        ),
      ],
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Text(value, style: Theme.of(context).textTheme.displayLarge),
          Text(label),
        ],
      ),
    );
  }
}
