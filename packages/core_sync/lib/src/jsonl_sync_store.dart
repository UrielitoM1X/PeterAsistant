import 'dart:convert';
import 'dart:io';

import 'package:core_contracts/core_contracts.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Result of scanning the shared Syncthing events directory.
final class SyncReadReport {
  const SyncReadReport({
    required this.events,
    required this.deviceFoldersScanned,
    required this.filesRead,
    required this.malformedLinesSkipped,
  });

  final List<SyncEventEnvelope> events;
  final int deviceFoldersScanned;
  final int filesRead;
  final int malformedLinesSkipped;
}

/// Device-partitioned append-only JSONL sync store.
///
/// Each device writes exclusively into `<syncRoot>/events/<deviceId>/<YYYY-MM-DD>.jsonl`
/// and reads from all device subdirectories, preventing Syncthing `.sync-conflict` files.
final class JsonlSyncStore {
  JsonlSyncStore({
    required this.syncRootPath,
    required this.localDeviceId,
    HlcClock? clock,
    Uuid? uuid,
    this.schemaVersion = 1,
  })  : assert(localDeviceId.isNotEmpty, 'localDeviceId cannot be empty'),
        clock = clock ?? HlcClock(nodeId: localDeviceId),
        _uuid = uuid ?? const Uuid();

  final String syncRootPath;
  final String localDeviceId;
  final HlcClock clock;
  final int schemaVersion;
  final Uuid _uuid;

  static final RegExp _safeIdPattern = RegExp(r'^[a-zA-Z0-9._-]+$');

  Directory get eventsRootDir => Directory(p.join(syncRootPath, 'events'));

  Directory get localDeviceDir {
    if (!_safeIdPattern.hasMatch(localDeviceId)) {
      throw ArgumentError.value(
        localDeviceId,
        'localDeviceId',
        'Must contain only alphanumeric characters, dots, dashes, or underscores.',
      );
    }
    return Directory(p.join(eventsRootDir.path, localDeviceId));
  }

  /// Appends a new immutable event to today's UTC JSONL file for this device.
  Future<SyncEventEnvelope> appendEvent({
    required String entityType,
    required String entityId,
    required Map<String, Object?> payload,
    SyncOperation operation = SyncOperation.upsert,
  }) async {
    final hlc = clock.tick();
    final envelope = SyncEventEnvelope(
      eventId: _uuid.v7(),
      deviceId: localDeviceId,
      hlc: hlc,
      schemaVersion: schemaVersion,
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      payload: payload,
    );

    await localDeviceDir.create(recursive: true);

    final utcDate = DateTime.fromMillisecondsSinceEpoch(hlc.physicalMs, isUtc: true);
    final fileName =
        '${utcDate.year.toString().padLeft(4, '0')}-${utcDate.month.toString().padLeft(2, '0')}-${utcDate.day.toString().padLeft(2, '0')}.jsonl';
    final file = File(p.join(localDeviceDir.path, fileName));

    final line = '${jsonEncode(envelope.toJson())}\n';
    await file.writeAsString(line, mode: FileMode.append, flush: true);
    return envelope;
  }

  /// Reads and deduplicates all events across every device folder,
  /// sorted deterministically by HLC timestamp.
  Future<SyncReadReport> readAllEvents() async {
    if (!await eventsRootDir.exists()) {
      return const SyncReadReport(
        events: [],
        deviceFoldersScanned: 0,
        filesRead: 0,
        malformedLinesSkipped: 0,
      );
    }

    final deduped = <String, SyncEventEnvelope>{};
    var foldersScanned = 0;
    var filesRead = 0;
    var malformedLines = 0;

    await for (final entity in eventsRootDir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      foldersScanned += 1;

      final files = await entity
          .list(followLinks: false)
          .where((e) => e is File && e.path.endsWith('.jsonl'))
          .cast<File>()
          .toList();
      files.sort((a, b) => a.path.compareTo(b.path));

      for (final file in files) {
        filesRead += 1;
        final lines = await file.readAsLines();
        for (final rawLine in lines) {
          final trimmed = rawLine.trim();
          if (trimmed.isEmpty) continue;
          try {
            final decoded = jsonDecode(trimmed);
            if (decoded is! Map<String, Object?>) {
              malformedLines += 1;
              continue;
            }
            final envelope = SyncEventEnvelope.fromJson(decoded);
            deduped[envelope.eventId] = envelope;
            if (envelope.deviceId != localDeviceId) {
              clock.receive(envelope.hlc);
            }
          } on FormatException {
            malformedLines += 1;
          } on TypeError {
            malformedLines += 1;
          }
        }
      }
    }

    final sorted = deduped.values.toList()
      ..sort((a, b) {
        final hlcCmp = a.hlc.compareTo(b.hlc);
        if (hlcCmp != 0) return hlcCmp;
        return a.eventId.compareTo(b.eventId);
      });

    return SyncReadReport(
      events: sorted,
      deviceFoldersScanned: foldersScanned,
      filesRead: filesRead,
      malformedLinesSkipped: malformedLines,
    );
  }

  /// Resolves final entity states via deterministic HLC Last-Write-Wins.
  /// Entities whose latest event is a TOMBSTONE are omitted from the returned map.
  Map<String, SyncEventEnvelope> materializeLatest(
    Iterable<SyncEventEnvelope> events, {
    String? entityTypeFilter,
  }) {
    final winners = <String, SyncEventEnvelope>{};
    for (final event in events) {
      if (entityTypeFilter != null && event.entityType != entityTypeFilter) {
        continue;
      }
      final key = '${event.entityType}:${event.entityId}';
      final existing = winners[key];
      if (existing == null || event.hlc.compareTo(existing.hlc) > 0) {
        winners[key] = event;
      }
    }

    winners.removeWhere((_, event) => event.operation == SyncOperation.tombstone);
    return winners;
  }
}
