import 'event_bus.dart';

/// Daily biometric summary shared across modules via core_contracts.
final class DailyHealthSummary {
  const DailyHealthSummary({
    required this.dateIso,
    required this.sleepMinutes,
    required this.steps,
    required this.syncedAtUtc,
    this.sleepStartUtc,
    this.sleepEndUtc,
  });

  /// Calendar date formatted as YYYY-MM-DD in local time.
  final String dateIso;
  final int sleepMinutes;
  final DateTime? sleepStartUtc;
  final DateTime? sleepEndUtc;
  final int steps;
  final DateTime syncedAtUtc;

  Map<String, Object?> toPayload() => <String, Object?>{
        'date': dateIso,
        'sleep_mins': sleepMinutes,
        'sleep_start': sleepStartUtc?.toIso8601String(),
        'sleep_end': sleepEndUtc?.toIso8601String(),
        'steps': steps,
        'synced_at': syncedAtUtc.toIso8601String(),
      };
}

/// Published by feature_health after an idempotent Health Connect read window.
final class HealthMetricsSyncedEvent implements DomainEvent {
  const HealthMetricsSyncedEvent({
    required this.summaries,
    required this.occurredAtUtc,
  });

  final List<DailyHealthSummary> summaries;

  @override
  final DateTime occurredAtUtc;
}
