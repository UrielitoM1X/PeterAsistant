import 'package:core_contracts/core_contracts.dart';

/// Raw sleep interval normalized to UTC.
final class SleepInterval {
  const SleepInterval({
    required this.startUtc,
    required this.endUtc,
  });

  final DateTime startUtc;
  final DateTime endUtc;

  Duration get duration => endUtc.difference(startUtc);
}

/// Pure Dart aggregator that merges overlapping sleep intervals and
/// combines daily sleep + step counts into idempotent [DailyHealthSummary] items.
final class HealthDailyAggregator {
  const HealthDailyAggregator();

  /// Formats a local calendar date as `YYYY-MM-DD`.
  static String formatDateIso(DateTime localDate) {
    final y = localDate.year.toString().padLeft(4, '0');
    final m = localDate.month.toString().padLeft(2, '0');
    final d = localDate.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Merges overlapping or contiguous intervals to prevent double counting.
  static List<SleepInterval> mergeOverlaps(List<SleepInterval> intervals) {
    final valid = intervals.where((i) => i.endUtc.isAfter(i.startUtc)).toList()
      ..sort((a, b) => a.startUtc.compareTo(b.startUtc));
    if (valid.isEmpty) return const [];

    final merged = <SleepInterval>[valid.first];
    for (var i = 1; i < valid.length; i++) {
      final current = valid[i];
      final previous = merged.last;
      if (!current.startUtc.isAfter(previous.endUtc)) {
        final newEnd = current.endUtc.isAfter(previous.endUtc)
            ? current.endUtc
            : previous.endUtc;
        merged[merged.length - 1] = SleepInterval(
          startUtc: previous.startUtc,
          endUtc: newEnd,
        );
      } else {
        merged.add(current);
      }
    }
    return merged;
  }

  /// Attributes each sleep session to the local calendar date on which it ends
  /// (wake-up day) and combines it with daily step totals.
  List<DailyHealthSummary> buildDailySummaries({
    required List<DateTime> localDays,
    required List<SleepInterval> sleepIntervals,
    required Map<String, int> stepsByDateIso,
    required DateTime syncedAtUtc,
  }) {
    final mergedSleep = mergeOverlaps(sleepIntervals);
    final sleepByDay = <String, List<SleepInterval>>{};

    for (final interval in mergedSleep) {
      final wakeLocal = interval.endUtc.toLocal();
      final dateKey = formatDateIso(wakeLocal);
      sleepByDay.putIfAbsent(dateKey, () => []).add(interval);
    }

    final summaries = <DailyHealthSummary>[];
    for (final day in localDays) {
      final dateIso = formatDateIso(day);
      final dayIntervals = sleepByDay[dateIso] ?? const <SleepInterval>[];

      var totalMinutes = 0;
      DateTime? earliestStart;
      DateTime? latestEnd;

      for (final interval in dayIntervals) {
        totalMinutes += interval.duration.inMinutes;
        if (earliestStart == null || interval.startUtc.isBefore(earliestStart)) {
          earliestStart = interval.startUtc;
        }
        if (latestEnd == null || interval.endUtc.isAfter(latestEnd)) {
          latestEnd = interval.endUtc;
        }
      }

      summaries.add(
        DailyHealthSummary(
          dateIso: dateIso,
          sleepMinutes: totalMinutes,
          sleepStartUtc: earliestStart,
          sleepEndUtc: latestEnd,
          steps: stepsByDateIso[dateIso] ?? 0,
          syncedAtUtc: syncedAtUtc,
        ),
      );
    }

    summaries.sort((a, b) => a.dateIso.compareTo(b.dateIso));
    return summaries;
  }
}
