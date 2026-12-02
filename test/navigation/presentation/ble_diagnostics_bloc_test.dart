import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/navigation/application/ble_diagnostics_facade_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/ble_observation.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/beacon_identifier.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/ble_scan_event.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/ble_scan_snapshot.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/models/android_ble_session_configuration.dart';
import 'package:rumbo_mobile_application/navigation/domain/repositories/ble_diagnostics_repository.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/permissions/ble_permission_service.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_bloc.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_event.dart';

class FakeBleDiagnosticsRepository
    implements BleDiagnosticsRepository<AndroidBleSessionConfiguration> {
  final controller = StreamController<BleScanEvent>.broadcast(sync: true);
  int discoverCalls = 0;
  int captureCalls = 0;
  int stopCalls = 0;
  int advertiseCalls = 0;
  int stopAdvertiseCalls = 0;
  int exportCalls = 0;

  @override
  Stream<BleScanEvent> get events => controller.stream;

  @override
  Future<void> discover() async => discoverCalls++;

  @override
  Future<void> startCapture(
    AndroidBleSessionConfiguration configuration,
  ) async {
    captureCalls++;
  }

  @override
  Future<void> stop() async => stopCalls++;

  @override
  Future<void> startReferenceAdvertiser(String beaconUuid) async =>
      advertiseCalls++;

  @override
  Future<void> stopReferenceAdvertiser() async => stopAdvertiseCalls++;

  @override
  Future<bool> exportCsv() async {
    exportCalls++;
    return true;
  }

  @override
  Future<BleScanSnapshot> snapshot() async => const BleScanSnapshot(
    status: 'idle',
    savedCount: 2,
    filePath: '/private/rumbo_rssi_reference.csv',
    message: '',
  );
}

class FakeBlePermissionService implements BlePermissionService {
  FakeBlePermissionService(this.granted);

  bool granted;
  bool advertiseGranted = true;

  @override
  Future<bool> requestScanPermissions() async => granted;

  @override
  Future<bool> requestAdvertisePermission() async => advertiseGranted;

  @override
  Future<void> openSettings() async {}
}

void main() {
  late FakeBleDiagnosticsRepository repository;
  late FakeBlePermissionService permissions;
  late BleDiagnosticsBloc bloc;

  setUp(() {
    repository = FakeBleDiagnosticsRepository();
    permissions = FakeBlePermissionService(true);
    bloc = BleDiagnosticsBloc(
      bleDiagnosticsFacadeService: BleDiagnosticsFacadeService(
        bleDiagnosticsRepository: repository,
        blePermissionService: permissions,
      ),
    );
  });

  tearDown(() async {
    if (!bloc.isClosed) await bloc.close();
    await repository.controller.close();
  });

  test('does not scan when permissions are denied', () async {
    permissions.granted = false;
    final completed = bloc.stream.firstWhere(
      (state) => state.status == 'permissionsDenied',
    );

    bloc.add(const BleDiscoveryRequested());
    await completed;

    expect(repository.discoverCalls, 0);
  });

  test('does not advertise when nearby-device permission is denied', () async {
    permissions.advertiseGranted = false;

    final started = await bloc.startReferenceAdvertiser('service-uuid');

    expect(started, isFalse);
    expect(repository.advertiseCalls, 0);
  });

  test('starts the reference advertiser through the repository', () async {
    final started = await bloc.startReferenceAdvertiser('service-uuid');

    expect(started, isTrue);
    expect(repository.advertiseCalls, 1);
  });

  test('CSV export and reference advertising remain independent', () async {
    expect(await bloc.startReferenceAdvertiser('service-uuid'), isTrue);
    final exported = bloc.stream.firstWhere(
      (state) => state.message == 'CSV exportado.',
    );
    bloc.add(const BleCsvExportRequested());
    await exported;
    expect(repository.advertiseCalls, 1);
    expect(repository.exportCalls, 1);
    expect(repository.stopAdvertiseCalls, 0);

    await bloc.stopReferenceAdvertiser();
    expect(repository.stopAdvertiseCalls, 1);
    expect(repository.stopCalls, 0);
  });

  test('does not start a second capture while one is active', () async {
    final configuration = AndroidBleSessionConfiguration(
      referenceLocation: 'Piso 1',
      condition: 'quieta',
      deviceAddresses: const ['AA:BB:CC:DD:EE:FF'],
      serviceUuids: const [],
    );
    final active = bloc.stream.firstWhere(
      (state) => state.status == 'scanning',
    );

    bloc.add(BleCaptureRequested(configuration));
    bloc.add(BleCaptureRequested(configuration));
    await active;
    await Future<void>.delayed(Duration.zero);

    expect(repository.captureCalls, 1);
  });

  test(
    'freezes only stable registered readings when a node capture stops',
    () async {
      const uuid = '11111111-1111-1111-1111-111111111111';
      final inventory = {
        for (final minor in [1, 2])
          BeaconIdentifier(uuid: uuid, major: 1, minor: minor),
      };
      final active = bloc.stream.firstWhere(
        (state) => state.status == 'scanning',
      );
      bloc.add(
        BleCaptureRequested(
          AndroidBleSessionConfiguration(
            referenceLocation: 'nodo',
            condition: 'quieto',
            deviceAddresses: const ['AA:BB:CC:DD:EE:FF'],
            serviceUuids: const [],
          ),
          surveyInventory: inventory,
        ),
      );
      await active;
      final observed = bloc.stream.firstWhere(
        (state) => state.observations.length == 3,
      );
      final now = DateTime.now();
      for (var sample = 0; sample < 4; sample++) {
        for (final minor in [1, 2, 3]) {
          repository.controller.add(
            BleObservationReceived(
              BleObservation(
                deviceId: 'beacon-$minor',
                rssi: -60,
                observedAt: now.add(Duration(milliseconds: sample)),
                manufacturerData:
                    '004C:0215111111111111111111111111111111110001000${minor}C5',
              ),
            ),
          );
        }
      }
      await observed;
      final done = bloc.stream.firstWhere((state) => state.survey != null);
      bloc.add(const BleScanStopRequested());
      final capture = (await done).survey!;
      expect(capture.signals.map((signal) => signal.id).toSet(), inventory);
      expect(capture.signals.every((signal) => signal.count == 4), isTrue);
    },
  );

  test(
    'forwards observations and saved count without distance conversion',
    () async {
      final observation = BleObservation(
        deviceId: 'AA:BB:CC:DD:EE:FF',
        rssi: -71,
        observedAt: DateTime.utc(2026, 1, 1),
      );
      final saved = bloc.stream.firstWhere((state) => state.savedCount == 3);

      repository.controller.add(BleObservationReceived(observation));
      repository.controller.add(const BleSampleSaved(3));
      await saved;

      expect(bloc.state.observations.single.rssi, -71);
      expect(bloc.state.savedCount, 3);
    },
  );

  test('closing diagnostics does not stop the native capture', () async {
    await bloc.close();
    expect(repository.stopCalls, 0);
  });

  test('busy discovery keeps the iBeacon when the results fill up', () async {
    final time = DateTime.utc(2026);
    final finished = bloc.stream.firstWhere(
      (state) => state.status == 'idle' && state.message == 'done',
    );
    repository.controller.add(
      BleObservationReceived(
        BleObservation(
          deviceId: 'beacon',
          rssi: -70,
          observedAt: time,
          manufacturerData:
              '004C:02151111111111111111111111111111111100010001C5',
        ),
      ),
    );
    for (var index = 0; index < 100; index++) {
      repository.controller.add(
        BleObservationReceived(
          BleObservation(
            deviceId: 'other-$index',
            rssi: -50,
            observedAt: time.add(Duration(seconds: index + 1)),
          ),
        ),
      );
    }
    repository.controller.add(const BleScanStatusChanged('idle', 'done'));

    final state = await finished;
    final ids = state.observations.map((observation) => observation.deviceId);
    expect(ids, hasLength(100));
    expect(ids, contains('beacon'));
    expect(ids, isNot(contains('other-0')));
  });

  test('exports the CSV only after capture is inactive', () async {
    final active = bloc.stream.firstWhere(
      (state) => state.status == 'scanning',
    );
    repository.controller.add(const BleScanStatusChanged('scanning', ''));
    await active;
    bloc.add(const BleCsvExportRequested());
    await Future<void>.delayed(Duration.zero);
    expect(repository.exportCalls, 0);

    final idle = bloc.stream.firstWhere((state) => state.status == 'idle');
    repository.controller.add(const BleScanStatusChanged('idle', ''));
    await idle;
    final exported = bloc.stream.firstWhere(
      (state) => state.message == 'CSV exportado.',
    );
    bloc.add(const BleCsvExportRequested());
    await exported;
    expect(repository.exportCalls, 1);
  });

  test(
    'discovery separates two iBeacons from other BLE advertisements',
    () async {
      final now = DateTime.now();
      final discovered = bloc.stream.firstWhere(
        (state) => state.status == 'discovering',
      );
      bloc.add(const BleDiscoveryRequested());
      await discovered;
      void announce(String mac, [String payload = '']) {
        repository.controller.add(
          BleObservationReceived(
            BleObservation(
              deviceId: mac,
              rssi: -60,
              observedAt: now,
              manufacturerData: payload,
            ),
          ),
        );
      }

      final finish = bloc.stream.firstWhere(
        (state) => state.status == 'discoveryComplete',
      );
      announce('AA', '004C:02151111111111111111111111111111111100010001C5');
      announce('AA');
      announce('BB', '004C:02151111111111111111111111111111111100010002C5');
      announce('CC', '004C:100100');
      repository.controller.add(
        const BleScanStatusChanged('discoveryComplete', ''),
      );
      final result = await finish;
      expect(result.observations, hasLength(3));
      expect(
        result.observations
            .where((entry) => entry.manufacturerData.startsWith('004C:0215'))
            .map((entry) => entry.deviceId),
        unorderedEquals(['AA', 'BB']),
      );

      final nextScan = bloc.stream.firstWhere(
        (state) => state.status == 'discovering',
      );
      bloc.add(const BleDiscoveryRequested());
      expect((await nextScan).observations, isEmpty);
      final noBeacons = bloc.stream.firstWhere(
        (state) => state.status == 'noBeacons',
      );
      announce('CC');
      repository.controller.add(
        const BleScanStatusChanged('discoveryComplete', ''),
      );
      expect((await noBeacons).observations.single.deviceId, 'CC');
    },
  );
}
