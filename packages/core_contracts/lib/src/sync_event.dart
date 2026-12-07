import 'hlc.dart';

enum SyncOperation {
  upsert('UPSERT'),
  tombstone('TOMBSTONE');

  const SyncOperation(this.wireValue);
  final String wireValue;

  static SyncOperation parse(String raw) {
    for (final op in values) {
      if (op.wireValue == raw) return op;
    }
    throw FormatException('Unknown SyncOperation: $raw');
  }
}

/// Immutable event envelope written to append-only JSONL files per device.
final class SyncEventEnvelope {
  const SyncEventEnvelope({
    required this.eventId,
    required this.deviceId,
    required this.hlc,
    required this.schemaVersion,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payload,
  });

  final String eventId;
  final String deviceId;
  final HlcTimestamp hlc;
  final int schemaVersion;
  final String entityType;
  final String entityId;
  final SyncOperation operation;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{
        'event_id': eventId,
        'device_id': deviceId,
        'hlc_timestamp': hlc.serialize(),
        'schema_version': schemaVersion,
        'entity_type': entityType,
        'entity_id': entityId,
        'operation': operation.wireValue,
        'payload': payload,
      };

  factory SyncEventEnvelope.fromJson(Map<String, Object?> json) {
    final rawPayload = json['payload'];
    final payload = rawPayload is Map
        ? rawPayload.map((k, v) => MapEntry(k.toString(), v))
        : <String, Object?>{};

    return SyncEventEnvelope(
      eventId: json['event_id'] as String,
      deviceId: json['device_id'] as String,
      hlc: HlcTimestamp.parse(json['hlc_timestamp'] as String),
      schemaVersion: (json['schema_version'] as num).toInt(),
      entityType: json['entity_type'] as String,
      entityId: json['entity_id'] as String,
      operation: SyncOperation.parse(json['operation'] as String),
      payload: payload,
    );
  }
}
