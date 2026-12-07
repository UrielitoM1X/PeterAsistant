import 'dart:async';
import 'dart:io';

import 'package:core_contracts/core_contracts.dart';
import 'package:core_sync/core_sync.dart';
import 'package:feature_health/feature_health.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  runApp(const PeterOsSpikeApp());
}

class PeterOsSpikeApp extends StatelessWidget {
  const PeterOsSpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Peter OS - Phase 0 Spike',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E5AA8),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const Phase0SpikeScreen(),
    );
  }
}

/// Composition root for the Phase 0 technical validation spike.
///
/// Wires isolated packages (`feature_health` -> `EventBus` -> `core_sync`)
/// without creating any direct dependency between feature modules and sync storage.
class Phase0SpikeScreen extends StatefulWidget {
  const Phase0SpikeScreen({super.key});

  @override
  State<Phase0SpikeScreen> createState() => _Phase0SpikeScreenState();
}

class _Phase0SpikeScreenState extends State<Phase0SpikeScreen> {
  late final EventBus _eventBus;
  late final HealthConnectService _healthService;
  late final StreamSubscription<HealthMetricsSyncedEvent> _healthSyncSub;

  late final TextEditingController _deviceIdController;
  late final TextEditingController _syncPathController;

  int _selectedTab = 0;

  // Health Connect spike state
  String _healthSdkStatus = 'Checking...';
  bool _healthLoading = false;
  HealthSyncResult? _lastHealthResult;
  int _autoExportedHealthEvents = 0;

  // Syncthing JSONL spike state
  String _syncLog = 'Ready to test device-partitioned JSONL sync.';
  SyncReadReport? _lastReadReport;
  Map<String, SyncEventEnvelope> _materialized = const {};
  bool _syncBusy = false;

  @override
  void initState() {
    super.initState();
    _eventBus = InMemoryEventBus();
    _healthService = HealthConnectService(eventBus: _eventBus);

    _deviceIdController = TextEditingController(
      text: Platform.isAndroid ? 'android-phone' : 'win-desktop',
    );
    _syncPathController = TextEditingController(
      text: _defaultSyncPath(),
    );

    // Modular Monolith wiring: feature_health emits domain events,
    // and the composition root forwards them to core_sync.
    _healthSyncSub = _eventBus.on<HealthMetricsSyncedEvent>().listen(
      _onHealthMetricsSynced,
    );

    unawaited(_initDiagnostics());
  }

  String _defaultSyncPath() {
    if (Platform.isAndroid) {
      return '/storage/emulated/0/PeterSync';
    }
    final userProfile = Platform.environment['USERPROFILE'];
    if (userProfile != null && userProfile.isNotEmpty) {
      return '$userProfile\\PeterSync';
    }
    return 'PeterSync';
  }

  Future<void> _initDiagnostics() async {
    final status = await _healthService.checkStatusLabel();
    if (!mounted) return;
    setState(() {
      _healthSdkStatus = status;
    });
  }

  JsonlSyncStore _buildSyncStore() {
    return JsonlSyncStore(
      syncRootPath: _syncPathController.text.trim(),
      localDeviceId: _deviceIdController.text.trim(),
    );
  }

  Future<void> _onHealthMetricsSynced(HealthMetricsSyncedEvent event) async {
    try {
      final store = _buildSyncStore();
      var exported = 0;
      for (final summary in event.summaries) {
        await store.appendEvent(
          entityType: 'health_metrics',
          entityId: summary.dateIso,
          payload: summary.toPayload(),
        );
        exported += 1;
      }
      if (!mounted) return;
      setState(() {
        _autoExportedHealthEvents += exported;
        _syncLog =
            'Auto-exported $exported health_metrics events via EventBus to ${store.localDeviceDir.path}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _syncLog = 'Health event export failed (check storage path/permission): $error';
      });
    }
  }

  Future<void> _runHealthSync() async {
    setState(() {
      _healthLoading = true;
    });

    try {
      if (Platform.isAndroid) {
        await Permission.activityRecognition.request();
      }
      final result = await _healthService.syncRollingWindow(windowDays: 7);
      if (!mounted) return;
      setState(() {
        _lastHealthResult = result;
        _healthSdkStatus = result.sdkStatusLabel;
      });
    } finally {
      if (mounted) {
        setState(() {
          _healthLoading = false;
        });
      }
    }
  }

  Future<void> _requestStoragePermission() async {
    if (!Platform.isAndroid) {
      setState(() {
        _syncLog = 'Windows desktop uses standard filesystem permissions.';
      });
      return;
    }

    final status = await Permission.manageExternalStorage.request();
    if (!mounted) return;
    setState(() {
      _syncLog = 'Android MANAGE_EXTERNAL_STORAGE status: ${status.name}';
    });
  }

  Future<void> _useAppSandboxFolder() async {
    final dir = await getApplicationDocumentsDirectory();
    if (!mounted) return;
    setState(() {
      _syncPathController.text = '${dir.path}${Platform.pathSeparator}PeterSync';
      _syncLog = 'Switched sync path to app documents directory.';
    });
  }

  Future<void> _writeSampleEvent() async {
    setState(() => _syncBusy = true);
    try {
      final store = _buildSyncStore();
      final envelope = await store.appendEvent(
        entityType: 'spike_ping',
        entityId: 'connectivity-check',
        payload: <String, Object?>{
          'source_os': Platform.operatingSystem,
          'written_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
      );
      if (!mounted) return;
      setState(() {
        _syncLog =
            'Appended event ${envelope.eventId} (HLC ${envelope.hlc}) to ${store.localDeviceDir.path}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _syncLog = 'Write error: $error';
      });
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  Future<void> _scanAllDevices() async {
    setState(() => _syncBusy = true);
    try {
      final store = _buildSyncStore();
      final report = await store.readAllEvents();
      final materialized = store.materializeLatest(report.events);
      if (!mounted) return;
      setState(() {
        _lastReadReport = report;
        _materialized = materialized;
        _syncLog =
            'Scanned ${report.deviceFoldersScanned} device folders, ${report.filesRead} JSONL files, ${report.events.length} events (${report.malformedLinesSkipped} skipped).';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _syncLog = 'Read error: $error';
      });
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  @override
  void dispose() {
    unawaited(_healthSyncSub.cancel());
    unawaited(_eventBus.dispose());
    _deviceIdController.dispose();
    _syncPathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Peter OS - Phase 0 Validation Spike'),
      ),
      body: _selectedTab == 0 ? _buildHealthTab() : _buildSyncTab(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: (index) => setState(() => _selectedTab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.favorite_outline),
            selectedIcon: Icon(Icons.favorite),
            label: 'Health Connect',
          ),
          NavigationDestination(
            icon: Icon(Icons.sync_outlined),
            selectedIcon: Icon(Icons.sync),
            label: 'Syncthing JSONL',
          ),
        ],
      ),
    );
  }

  Widget _buildHealthTab() {
    final result = _lastHealthResult;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Health Connect Status',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text('Platform: ${Platform.operatingSystem}'),
                Text('SDK Status: $_healthSdkStatus'),
                Text('Auto-exported via EventBus: $_autoExportedHealthEvents events'),
                if (result != null) ...[
                  Text('Background Read Authorized: ${result.backgroundAuthorized}'),
                  Text('Raw Sleep Sessions Found: ${result.rawSleepPointsCount}'),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _healthLoading ? null : _runHealthSync,
                  icon: const Icon(Icons.watch),
                  label: Text(
                    _healthLoading
                        ? 'Reading Health Connect...'
                        : 'Request Permissions & Sync 7 Days',
                  ),
                ),
              ],
            ),
          ),
        ),
        if (result?.errorMessage != null) ...[
          const SizedBox(height: 12),
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                result!.errorMessage!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
            ),
          ),
        ],
        if (result != null && result.summaries.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Rolling 7-Day Window',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final day in result.summaries.reversed)
            Card(
              child: ListTile(
                title: Text(day.dateIso),
                subtitle: Text(
                  'Sleep: ${(day.sleepMinutes / 60).toStringAsFixed(2)} h (${day.sleepMinutes} min)',
                ),
                trailing: Text(
                  '${day.steps} steps',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildSyncTab() {
    final report = _lastReadReport;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Syncthing Shared Folder Configuration',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _deviceIdController,
                  decoration: const InputDecoration(
                    labelText: 'Device ID (folder partition)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _syncPathController,
                  decoration: const InputDecoration(
                    labelText: 'Sync Root Path',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (Platform.isAndroid)
                      OutlinedButton.icon(
                        onPressed: _syncBusy ? null : _requestStoragePermission,
                        icon: const Icon(Icons.folder_open),
                        label: const Text('Grant All Files Access'),
                      ),
                    OutlinedButton.icon(
                      onPressed: _syncBusy ? null : _useAppSandboxFolder,
                      icon: const Icon(Icons.home_outlined),
                      label: const Text('Use Sandbox Fallback'),
                    ),
                    FilledButton.icon(
                      onPressed: _syncBusy ? null : _writeSampleEvent,
                      icon: const Icon(Icons.add),
                      label: const Text('Write Test Event'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _syncBusy ? null : _scanAllDevices,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Scan & Materialize LWW'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SelectableText(
                  _syncLog,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (_materialized.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Materialized LWW State (${_materialized.length} entities)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final entry in _materialized.entries)
            Card(
              child: ListTile(
                title: Text(entry.key),
                subtitle: Text(
                  'Device: ${entry.value.deviceId} | HLC: ${entry.value.hlc}\nPayload: ${entry.value.payload}',
                ),
              ),
            ),
        ],
        if (report != null && report.events.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Raw Event Log (${report.events.length})',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final event in report.events.reversed.take(15))
            ListTile(
              dense: true,
              title: Text('${event.entityType}:${event.entityId} (${event.operation.wireValue})'),
              subtitle: Text('${event.deviceId} @ ${event.hlc}'),
            ),
        ],
      ],
    );
  }
}
