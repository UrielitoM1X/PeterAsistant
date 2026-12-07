import 'package:core_contracts/core_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('HlcClock', () {
    test('advances monotonically even when wall clock goes backwards', () {
      var wallMs = 1700000000000;
      final clock = HlcClock(nodeId: 'pc-main', nowMsProvider: () => wallMs);

      final t1 = clock.tick();
      wallMs -= 5000; // simulated backward drift
      final t2 = clock.tick();

      expect(t2.compareTo(t1), greaterThan(0));
      expect(t2.physicalMs, equals(t1.physicalMs));
      expect(t2.counter, equals(t1.counter + 1));
    });

    test('receive advances past remote timestamp with ahead clock', () {
      final local = HlcClock(nodeId: 'android-aux', nowMsProvider: () => 1700000000000);
      final remote = HlcTimestamp(
        physicalMs: 1700000060000,
        counter: 3,
        nodeId: 'pc-main',
      );

      final merged = local.receive(remote);
      expect(merged.compareTo(remote), greaterThan(0));
      expect(merged.physicalMs, equals(remote.physicalMs));
      expect(merged.counter, equals(4));
      expect(merged.nodeId, equals('android-aux'));
    });

    test('serializes and parses losslessly with lexicographic order', () {
      const a = HlcTimestamp(physicalMs: 1700000000000, counter: 1, nodeId: 'a-node');
      const b = HlcTimestamp(physicalMs: 1700000000000, counter: 2, nodeId: 'a-node');
      const c = HlcTimestamp(physicalMs: 1700000000001, counter: 0, nodeId: 'a-node');

      expect(HlcTimestamp.parse(a.serialize()), equals(a));
      expect(a.serialize().compareTo(b.serialize()), lessThan(0));
      expect(b.serialize().compareTo(c.serialize()), lessThan(0));
    });
  });

  group('InMemoryEventBus', () {
    test('delivers only events matching subscribed type', () async {
      final bus = InMemoryEventBus();
      addTearDown(bus.dispose);

      final received = <HealthMetricsSyncedEvent>[];
      final sub = bus.on<HealthMetricsSyncedEvent>().listen(received.add);
      addTearDown(sub.cancel);

      bus.publish(
        HealthMetricsSyncedEvent(
          summaries: [
            DailyHealthSummary(
              dateIso: '2026-12-06',
              sleepMinutes: 450,
              steps: 8200,
              syncedAtUtc: DateTime.utc(2026, 12, 6, 12),
            ),
          ],
          occurredAtUtc: DateTime.utc(2026, 12, 6, 12),
        ),
      );

      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(1));
      expect(received.first.summaries.first.sleepMinutes, equals(450));
    });
  });
}
