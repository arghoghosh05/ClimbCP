import 'package:climbcp/features/stats/stats_dedup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dedupe solved totals across platforms', () {
    final totals = deduplicateSolvedTotals([
      ['1a', '1420c'],
      ['1420c', 'abc001a'],
    ]);
    expect(totals.rawCount, 4);
    expect(totals.deduplicatedCount, 3);
  });

  test('dedupes adjacent Div1 Div2-style problem keys', () {
    final totals = deduplicateSolvedTotals([
      ['1500A'],
      ['1499A'],
    ]);
    expect(totals.rawCount, 2);
    expect(totals.deduplicatedCount, 1);
  });
}
