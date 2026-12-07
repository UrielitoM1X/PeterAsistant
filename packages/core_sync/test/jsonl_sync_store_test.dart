import 'dart:io';

import 'package:core_contracts/core_contracts.dart';
import 'package:core_sync/core_sync.dart';
import 'package:test/test.dart';

void main() {
  group('JsonlSyncStore', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('peter_sync_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('writes into isolated device directories and merges deterministically', () async {
      final pcStore = JsonlSyncStore(
        syncRootPath: tempDir.path,
        localDeviceId: 'win-desktop',
        clock: HlcClock(nodeId: 'win-desktop', nowMsProvider: () => 1700000001000),
      );
      final phoneStore = JsonlSyncStore(
        syncRootPath: tempDir.path,
        localDeviceId: 'android-phone',
        clock: HlcClock(nodeId: 'android-phone', nowMsProvider: () => 1700000002000),
      );

      await pcStore.appendEvent(
        entityType: 'health_metrics',
        entityId: '2026-12-06',
        payload: {'steps': 4000},
      );
      await phoneStore.appendEvent(
        entityType: 'health_metrics',
        entityId: '2026-12-06',
        payload: {'steps': 8500},
      );

      expect(await pcStore.localDeviceDir.exists(), isTrue);
      expect(await phoneStore.localDeviceDir.exists(), isTrue);

      final report = await pcStore.readAllEvents();
      expect(report.deviceFoldersScanned, equals(2));
      expect(report.filesRead, equals(2));
      expect(report.events, hasLength(2));

      final latest = pcStore.materializeLatest(report.events);
      expect(latest['health_metrics:2026-12-06']?.payload['steps'], equals(8500));
    });

    test('tombstone removes entity in materialized state', () async {
      var now = 1700000001000;
      final store = JsonlSyncStore(
        syncRootPath: tempDir.path,
        localDeviceId: 'win-laptop',
        clock: HlcClock(nodeId: 'win-laptop', nowMsProvider: () => now),
      );

      await store.appendEvent(
        entityType: 'transactions',
        entityId: 'tx-1',
        payload: {'amount_minor': 1500},
      );
      now += 1000;
      await store.appendEvent(
        entityType: 'transactions',
        entityId: 'tx-1',
        payload: const {},
        operation: SyncOperation.tombstone,
      );

      final report = await store.readAllEvents();
      final latest = store.materializeLatest(report.events);
      expect(latest.containsKey('transactions:tx-1'), isFalse);
    });
  });
}
