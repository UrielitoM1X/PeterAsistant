import 'package:feature_health/src/health_aggregator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HealthDailyAggregator', () {
    test('merges overlapping sleep intervals to avoid double counting', () {
      final merged = HealthDailyAggregator.mergeOverlaps([
        SleepInterval(
          startUtc: DateTime.utc(2026, 12, 6, 4, 0),
          endUtc: DateTime.utc(2026, 12, 6, 8, 0),
        ),
        SleepInterval(
          startUtc: DateTime.utc(2026, 12, 6, 7, 30),
          endUtc: DateTime.utc(2026, 12, 6, 11, 0),
        ),
      ]);

      expect(merged, hasLength(1));
      expect(merged.first.duration.inMinutes, equals(420));
    });

    test('builds daily summaries combining sleep and steps per date', () {
      const aggregator = HealthDailyAggregator();
      final wakeLocal = DateTime(2026, 12, 6, 7, 0);
      final sleepStart = wakeLocal.subtract(const Duration(hours: 7, minutes: 30)).toUtc();
      final sleepEnd = wakeLocal.toUtc();

      final summaries = aggregator.buildDailySummaries(
        localDays: [DateTime(2026, 12, 5), DateTime(2026, 12, 6)],
        sleepIntervals: [
          SleepInterval(startUtc: sleepStart, endUtc: sleepEnd),
        ],
        stepsByDateIso: {'2026-12-05': 6100, '2026-12-06': 9450},
        syncedAtUtc: DateTime.utc(2026, 12, 6, 18, 0),
      );

      expect(summaries, hasLength(2));
      expect(summaries[0].dateIso, equals('2026-12-05'));
      expect(summaries[0].sleepMinutes, equals(0));
      expect(summaries[0].steps, equals(6100));

      expect(summaries[1].dateIso, equals('2026-12-06'));
      expect(summaries[1].sleepMinutes, equals(450));
      expect(summaries[1].steps, equals(9450));
    });
  });
}
