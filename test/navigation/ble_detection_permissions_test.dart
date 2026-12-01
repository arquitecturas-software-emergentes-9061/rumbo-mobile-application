import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rumbo_mobile_application/navigation/application/indoor_navigation_cubit.dart';
import 'package:rumbo_mobile_application/navigation/application/navigation_scan_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/beacon_identifier.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/ble_observation.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/ble_scan_event.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/navigation/domain/repositories/indoor_navigation_repository.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/rssi_window_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/android_navigation_scan_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/ble_platform_data_provider.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/permissions/ble_permission_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/repositories/indoor_navigation_http_repository.dart';
import 'package:rumbo_mobile_application/shared/infrastructure/config/api_configuration.dart';

const uuid = '00000000-0000-0000-0000-000000000001';
final time = DateTime.utc(2026, 11, 29, 10);
final registeredA = BeaconIdentifier(uuid: uuid, major: 1, minor: 2);
final registeredB = BeaconIdentifier(uuid: uuid, major: 1, minor: 3);
final stranger = BeaconIdentifier(uuid: uuid, major: 9, minor: 9);
const target = NavigationTarget(siteId: 'site', nodeId: 'b', name: 'Consulta');

/// iBeacon manufacturer data for [id] as the native scanner reports it.
String payload(BeaconIdentifier id) {
  String hex(int value) => value.toRadixString(16).padLeft(4, '0');
  return '004C:0215${id.uuid.replaceAll('-', '')}${hex(id.major)}${hex(id.minor)}C5';
}

BleObservationReceived seen(
  BeaconIdentifier id, {
  int rssi = -60,
  int ms = 0,
}) => BleObservationReceived(
  BleObservation(
    deviceId: 'device-${id.minor}',
    rssi: rssi,
    observedAt: time.add(Duration(milliseconds: ms)),
    manufacturerData: payload(id),
  ),
);

/// The filter only trusts a beacon after three readings inside its window.
void burst(
  StreamController<BleScanEvent> into,
  BeaconIdentifier id, {
  int rssi = -60,
}) {
  for (var i = 0; i < 3; i++) {
    into.add(seen(id, rssi: rssi, ms: i * 100));
  }
}

class FakeScan implements NavigationScanService {
  final controller = StreamController<BleScanEvent>.broadcast();
  Set<BeaconIdentifier>? inventory;
  Object? failure;
  int stops = 0;
  @override
  Stream<BleScanEvent> get events => controller.stream;
  @override
  Future<void> start(Set<BeaconIdentifier> inventory) async {
    if (failure != null) throw failure!;
    this.inventory = inventory;
  }

  @override
  Future<void> stop() async => stops++;
}

class FakeRepository implements IndoorNavigationRepository {
  @override
  Future<Map<BeaconIdentifier, String>> beaconNames(String siteId) async => {};
  FakeRepository(this.registered);
  final Set<BeaconIdentifier> registered;
  final resolved = <List<BeaconIdentifier>>[];
  @override
  Future<Set<BeaconIdentifier>> beacons(String siteId) async => registered;
  @override
  Future<IndoorPosition?> resolve(
    String siteId,
    List<FilteredBeacon> signals,
  ) async {
    resolved.add(signals.map((s) => s.id).toList());
    return null;
  }

  @override
  Future<PublishedRoute> route(NavigationTarget t, IndoorPosition o) =>
      throw UnimplementedError();
}

class FakePermissions implements BlePermissionService {
  FakePermissions(this.granted);
  final bool granted;
  int requests = 0;
  @override
  Future<bool> requestScanPermissions() async {
    requests++;
    return granted;
  }

  @override
  Future<bool> requestAdvertisePermission() async => granted;
  @override
  Future<void> openSettings() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeScan scan;
  late FakeRepository repository;
  late IndoorNavigationCubit cubit;

  setUp(() {
    scan = FakeScan();
    repository = FakeRepository({registeredA, registeredB});
    cubit = IndoorNavigationCubit(repository, scan, clock: () => time);
  });

  tearDown(() async {
    await cubit.close();
    await scan.controller.close();
  });

  group('registered beacons', () {
    test(
      'scanning is limited to the registered inventory of the site',
      () async {
        await cubit.start(target);
        expect(scan.inventory, {registeredA, registeredB});
        expect(cubit.state.quality, LocationQuality.searching);
      },
    );

    test('registered beacons are detected and sent to positioning', () async {
      await cubit.start(target);
      burst(scan.controller, registeredA, rssi: -58);
      burst(scan.controller, registeredB, rssi: -71);
      await pumpEventQueue();
      expect(
        repository.resolved.single,
        unorderedEquals([registeredA, registeredB]),
      );
    });

    test('beacons that are not registered are ignored', () async {
      await cubit.start(target);
      burst(scan.controller, registeredA);
      burst(scan.controller, stranger);
      scan.controller.add(
        BleObservationReceived(
          BleObservation(
            deviceId: 'phone',
            rssi: -40,
            observedAt: time,
            manufacturerData: '0006:0109',
          ),
        ),
      );
      await pumpEventQueue();
      expect(repository.resolved, isEmpty);
      burst(scan.controller, registeredB);
      await pumpEventQueue();
      expect(repository.resolved.single, isNot(contains(stranger)));
    });

    test('a site without registered beacons cannot start locating', () async {
      final empty = FakeScan();
      final other = IndoorNavigationCubit(
        FakeRepository({}),
        empty,
        clock: () => time,
      );
      await other.start(target);
      expect(empty.inventory, isNull);
      expect(other.state.quality, LocationQuality.error);
      expect(other.state.message, contains('no tiene balizas activas'));
      await other.close();
      await empty.controller.close();
    });

    test(
      'the HTTP inventory maps registered beacons and rejects bad rows',
      () async {
        Uri? asked;
        var body = jsonEncode([
          {'uuid': uuid, 'major': 1, 'minor': 2},
          {'uuid': uuid, 'major': 1, 'minor': 3},
        ]);
        final client = MockClient((request) async {
          asked = request.url;
          return http.Response(body, 200);
        });
        final http_ = IndoorNavigationHttpRepository(
          client,
          ApiConfiguration(baseUrl: Uri.parse('https://example.test')),
        );
        expect(await http_.beacons('site 1'), {registeredA, registeredB});
        expect(asked!.path, '/api/v1/navigation/sites/site%201/beacons');
        body = jsonEncode([
          {'uuid': uuid, 'major': 'one'},
        ]);
        await expectLater(
          http_.beacons('site'),
          throwsA(isA<NavigationFailure>()),
        );
      },
    );
  });

  group('denied permissions', () {
    test('denied permissions at start stop the session safely', () async {
      scan.failure = const NavigationFailure(
        'Autoriza Bluetooth y ubicación precisa para continuar.',
      );
      await cubit.start(target);
      expect(cubit.state.quality, LocationQuality.error);
      expect(cubit.state.message, contains('Autoriza Bluetooth'));
      burst(scan.controller, registeredA);
      burst(scan.controller, registeredB);
      await pumpEventQueue();
      expect(repository.resolved, isEmpty);
    });

    for (final status in ['permissionsDenied', 'bluetoothOff', 'locationOff']) {
      test(
        '$status while scanning suspends guidance with a clear message',
        () async {
          await cubit.start(target);
          scan.controller.add(BleScanStatusChanged(status, ''));
          await pumpEventQueue();
          expect(cubit.state.quality, LocationQuality.error);
          expect(
            cubit.state.message,
            'Revisa Bluetooth, permisos y ubicación.',
          );
          expect(cubit.state.spatialReferenceReady, isFalse);
          expect(cubit.state.mode, GuidanceMode.map);
        },
      );
    }

    test(
      'the native message is kept when the platform explains the denial',
      () async {
        await cubit.start(target);
        scan.controller.add(
          const BleScanStatusChanged(
            'permissionsDenied',
            'Permiso de dispositivos cercanos denegado.',
          ),
        );
        await pumpEventQueue();
        expect(
          cubit.state.message,
          'Permiso de dispositivos cercanos denegado.',
        );
      },
    );

    group('Android scanner', () {
      const channel = MethodChannel('com.uitopic.rumbo/ble_scan');
      final calls = <MethodCall>[];
      setUp(() {
        calls.clear();
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return null;
            });
      });
      tearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      test('never starts the native scan without permissions', () async {
        final permissions = FakePermissions(false);
        final service = AndroidNavigationScanService(
          const BlePlatformDataProvider(),
          permissions,
        );
        await expectLater(
          service.start({registeredA}),
          throwsA(
            isA<NavigationFailure>().having(
              (f) => f.message,
              'message',
              contains('Autoriza Bluetooth'),
            ),
          ),
        );
        expect(permissions.requests, 1);
        expect(calls, isEmpty);
        await service.stop();
        expect(calls, isEmpty);
      });

      test(
        'with permissions it scans only the registered identities',
        () async {
          final service = AndroidNavigationScanService(
            const BlePlatformDataProvider(),
            FakePermissions(true),
          );
          await service.start({registeredA, registeredB});
          expect(calls.single.method, 'startNavigation');
          expect(
            (calls.single.arguments as Map)['beaconIdentities'],
            unorderedEquals(['$registeredA', '$registeredB']),
          );
        },
      );
    });
  });
}
