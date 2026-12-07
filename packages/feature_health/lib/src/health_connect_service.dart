import 'dart:io';

import 'package:core_contracts/core_contracts.dart';
import 'package:health/health.dart';

import 'health_aggregator.dart';

/// Diagnostic snapshot returned by [HealthConnectService].
final class HealthSyncResult {
  const HealthSyncResult({
    required this.summaries,
    required this.sdkStatusLabel,
    required this.backgroundAuthorized,
    required this.rawSleepPointsCount,
    this.errorMessage,
  });

  final List<DailyHealthSummary> summaries;
  final String sdkStatusLabel;
  final bool backgroundAuthorized;
  final int rawSleepPointsCount;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null;
}

/// Isolated Health Connect reader for Android.
///
/// Emits [HealthMetricsSyncedEvent] through [EventBus] without depending on core_sync.
final class HealthConnectService {
  HealthConnectService({
    required EventBus eventBus,
    Health? health,
    HealthDailyAggregator aggregator = const HealthDailyAggregator(),
  })  : _eventBus = eventBus,
        _health = health ?? Health(),
        _aggregator = aggregator;

  final EventBus _eventBus;
  final Health _health;
  final HealthDailyAggregator _aggregator;

  static const List<HealthDataType> _readTypes = <HealthDataType>[
    HealthDataType.SLEEP_SESSION,
    HealthDataType.STEPS,
  ];

  bool _configured = false;

  Future<void> _ensureConfigured() async {
    if (_configured) return;
    await _health.configure();
    _configured = true;
  }

  /// Checks Health Connect SDK status on Android; returns a safe label on desktop.
  Future<String> checkStatusLabel() async {
    if (!Platform.isAndroid) {
      return 'Not Android (${Platform.operatingSystem}) - Health Connect runs on Android node only';
    }
    await _ensureConfigured();
    final status = await _health.getHealthConnectSdkStatus();
    return status?.name ?? 'unknown';
  }

  /// Requests permissions and reads a rolling window of [windowDays] local days.
  Future<HealthSyncResult> syncRollingWindow({
    int windowDays = 7,
    bool requestBackgroundPermission = true,
  }) async {
    if (!Platform.isAndroid) {
      return HealthSyncResult(
        summaries: const [],
        sdkStatusLabel: 'unsupported_${Platform.operatingSystem}',
        backgroundAuthorized: false,
        rawSleepPointsCount: 0,
        errorMessage: 'Health Connect is only available on Android devices.',
      );
    }

    try {
      await _ensureConfigured();
      final status = await _health.getHealthConnectSdkStatus();
      final statusLabel = status?.name ?? 'unknown';
      if (status != HealthConnectSdkStatus.sdkAvailable) {
        return HealthSyncResult(
          summaries: const [],
          sdkStatusLabel: statusLabel,
          backgroundAuthorized: false,
          rawSleepPointsCount: 0,
          errorMessage: 'Health Connect SDK is not available ($statusLabel).',
        );
      }

      final permissions = List<HealthDataAccess>.filled(
        _readTypes.length,
        HealthDataAccess.READ,
      );

      final alreadyGranted =
          await _health.hasPermissions(_readTypes, permissions: permissions) ?? false;
      final granted = alreadyGranted ||
          await _health.requestAuthorization(_readTypes, permissions: permissions);

      if (!granted) {
        return HealthSyncResult(
          summaries: const [],
          sdkStatusLabel: statusLabel,
          backgroundAuthorized: false,
          rawSleepPointsCount: 0,
          errorMessage: 'Health Connect READ permissions were not granted.',
        );
      }

      var backgroundAuthorized = false;
      if (requestBackgroundPermission) {
        backgroundAuthorized =
            await _health.requestHealthDataInBackgroundAuthorization();
      }

      final nowLocal = DateTime.now();
      final todayStart = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
      final localDays = List<DateTime>.generate(
        windowDays,
        (index) => todayStart.subtract(Duration(days: windowDays - 1 - index)),
      );

      // Start 12 hours earlier to capture overnight sleep sessions that began the night before.
      final sleepWindowStart = localDays.first.subtract(const Duration(hours: 12));
      final rawPoints = await _health.getHealthDataFromTypes(
        types: const [HealthDataType.SLEEP_SESSION],
        startTime: sleepWindowStart,
        endTime: nowLocal,
      );
      final dedupedPoints = _health.removeDuplicates(rawPoints);

      final sleepIntervals = dedupedPoints
          .map(
            (point) => SleepInterval(
              startUtc: point.dateFrom.toUtc(),
              endUtc: point.dateTo.toUtc(),
            ),
          )
          .toList();

      final stepsByDateIso = <String, int>{};
      for (final dayStart in localDays) {
        final nextDay = dayStart.add(const Duration(days: 1));
        final endTime = nextDay.isAfter(nowLocal) ? nowLocal : nextDay;
        final steps = await _health.getTotalStepsInInterval(dayStart, endTime) ?? 0;
        stepsByDateIso[HealthDailyAggregator.formatDateIso(dayStart)] = steps;
      }

      final syncedAtUtc = DateTime.now().toUtc();
      final summaries = _aggregator.buildDailySummaries(
        localDays: localDays,
        sleepIntervals: sleepIntervals,
        stepsByDateIso: stepsByDateIso,
        syncedAtUtc: syncedAtUtc,
      );

      _eventBus.publish(
        HealthMetricsSyncedEvent(
          summaries: summaries,
          occurredAtUtc: syncedAtUtc,
        ),
      );

      return HealthSyncResult(
        summaries: summaries,
        sdkStatusLabel: statusLabel,
        backgroundAuthorized: backgroundAuthorized,
        rawSleepPointsCount: dedupedPoints.length,
      );
    } catch (error) {
      return HealthSyncResult(
        summaries: const [],
        sdkStatusLabel: 'error',
        backgroundAuthorized: false,
        rawSleepPointsCount: 0,
        errorMessage: error.toString(),
      );
    }
  }
}
