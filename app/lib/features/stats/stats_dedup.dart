class SolvedTotals {
  const SolvedTotals({required this.rawCount, required this.deduplicatedCount});
  final int rawCount;
  final int deduplicatedCount;
}

List<String> solvedCanonicalKeys(
  Iterable<Map<String, dynamic>> solveRows,
  Map<String, String> canonicalKeysByProblem,
) {
  return solveRows.where((row) => row['first_ac_at'] != null).map((row) {
    final problemKey = row['problem_key'] as String;
    return canonicalKeysByProblem[problemKey] ?? problemKey;
  }).toList();
}

SolvedTotals deduplicateSolvedTotals(List<List<String>> platformSolvedKeys) {
  final canonical = <String>{};
  final cfVariants = <String, Set<int>>{};
  var raw = 0;
  for (final keys in platformSolvedKeys) {
    raw += keys.length;
    for (final key in keys) {
      final normalized = key.trim().toLowerCase();
      final match = RegExp(r'^(\d+)([a-z]\d*)$').firstMatch(normalized);
      if (match != null) {
        final contestId = int.tryParse(match.group(1)!);
        final suffix = match.group(2)!;
        if (contestId != null) {
          (cfVariants[suffix] ??= <int>{}).add(contestId);
          continue;
        }
      }
      canonical.add(normalized);
    }
  }
  for (final entry in cfVariants.entries) {
    final ids = entry.value.toList()..sort();
    var adjacent = false;
    for (var i = 1; i < ids.length; i++) {
      if ((ids[i] - ids[i - 1]).abs() <= 1) adjacent = true;
    }
    if (adjacent) {
      canonical.add('cf:${entry.key}');
    } else {
      for (final id in ids) {
        canonical.add('cf:$id:${entry.key}');
      }
    }
  }
  return SolvedTotals(rawCount: raw, deduplicatedCount: canonical.length);
}
