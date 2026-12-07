import 'dart:math' as math;

/// Immutable Hybrid Logical Clock (HLC) timestamp.
///
/// Format: `<13-digit-zero-padded-ms>-<4-digit-hex-counter>-<nodeId>`.
/// Lexicographical comparison matches causal ordering when lengths are fixed.
final class HlcTimestamp implements Comparable<HlcTimestamp> {
  const HlcTimestamp({
    required this.physicalMs,
    required this.counter,
    required this.nodeId,
  });

  final int physicalMs;
  final int counter;
  final String nodeId;

  String serialize() {
    final msPart = physicalMs.toString().padLeft(13, '0');
    final counterPart = counter.toRadixString(16).padLeft(4, '0');
    return '$msPart-$counterPart-$nodeId';
  }

  factory HlcTimestamp.parse(String raw) {
    final firstDash = raw.indexOf('-');
    if (firstDash == -1) {
      throw FormatException('Invalid HLC timestamp: $raw');
    }
    final secondDash = raw.indexOf('-', firstDash + 1);
    if (secondDash == -1) {
      throw FormatException('Invalid HLC timestamp: $raw');
    }
    final physicalMs = int.parse(raw.substring(0, firstDash));
    final counter = int.parse(raw.substring(firstDash + 1, secondDash), radix: 16);
    final nodeId = raw.substring(secondDash + 1);
    if (nodeId.isEmpty) {
      throw FormatException('Missing nodeId in HLC timestamp: $raw');
    }
    return HlcTimestamp(
      physicalMs: physicalMs,
      counter: counter,
      nodeId: nodeId,
    );
  }

  @override
  int compareTo(HlcTimestamp other) {
    final msCompare = physicalMs.compareTo(other.physicalMs);
    if (msCompare != 0) return msCompare;
    final counterCompare = counter.compareTo(other.counter);
    if (counterCompare != 0) return counterCompare;
    return nodeId.compareTo(other.nodeId);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HlcTimestamp &&
          physicalMs == other.physicalMs &&
          counter == other.counter &&
          nodeId == other.nodeId;

  @override
  int get hashCode => Object.hash(physicalMs, counter, nodeId);

  @override
  String toString() => serialize();
}

/// Generates monotonically increasing Hybrid Logical Clock timestamps
/// resistant to wall-clock skew across devices.
final class HlcClock {
  HlcClock({
    required this.nodeId,
    int Function()? nowMsProvider,
    HlcTimestamp? initial,
  })  : assert(nodeId.isNotEmpty, 'nodeId cannot be empty'),
        _nowMs = nowMsProvider ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch),
        _lastPhysicalMs = initial?.physicalMs ?? 0,
        _lastCounter = initial?.counter ?? 0;

  final String nodeId;
  final int Function() _nowMs;

  int _lastPhysicalMs;
  int _lastCounter;

  HlcTimestamp get current => HlcTimestamp(
        physicalMs: _lastPhysicalMs,
        counter: _lastCounter,
        nodeId: nodeId,
      );

  /// Produces the next local HLC timestamp.
  HlcTimestamp tick() {
    final wallMs = _nowMs();
    if (wallMs > _lastPhysicalMs) {
      _lastPhysicalMs = wallMs;
      _lastCounter = 0;
    } else {
      _lastCounter += 1;
    }
    return current;
  }

  /// Merges a remote HLC timestamp into this clock and advances monotonically.
  HlcTimestamp receive(HlcTimestamp remote) {
    final wallMs = _nowMs();
    final nextPhysical = math.max(math.max(_lastPhysicalMs, remote.physicalMs), wallMs);

    if (nextPhysical == _lastPhysicalMs && nextPhysical == remote.physicalMs) {
      _lastCounter = math.max(_lastCounter, remote.counter) + 1;
    } else if (nextPhysical == _lastPhysicalMs) {
      _lastCounter += 1;
    } else if (nextPhysical == remote.physicalMs) {
      _lastCounter = remote.counter + 1;
    } else {
      _lastCounter = 0;
    }

    _lastPhysicalMs = nextPhysical;
    return current;
  }
}
