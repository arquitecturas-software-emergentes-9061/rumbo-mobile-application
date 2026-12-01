import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/analytics/application/navigation_session_recorder.dart';
import 'package:rumbo_mobile_application/analytics/domain/navigation_session.dart';
import 'package:rumbo_mobile_application/navigation/application/indoor_navigation_cubit.dart';
import 'package:rumbo_mobile_application/navigation/application/navigation_scan_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/beacon_identifier.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/ble_scan_event.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/navigation/domain/repositories/indoor_navigation_repository.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/rssi_window_service.dart';

import 'feedback_fixtures.dart';

class _Scan implements NavigationScanService {
  final controller = StreamController<BleScanEvent>.broadcast();
  @override
  Stream<BleScanEvent> get events => controller.stream;
  @override
  Future<void> start(Set<BeaconIdentifier> inventory) async {}
  @override
  Future<void> stop() async {}
}

class _Routes implements IndoorNavigationRepository {
  @override
  Future<Map<BeaconIdentifier, String>> beaconNames(String siteId) async => {};

  @override
  Future<Set<BeaconIdentifier>> beacons(String site) async => {
    BeaconIdentifier(
      uuid: '00000000-0000-0000-0000-000000000001',
      major: 1,
      minor: 2,
    ),
  };
  @override
  Future<IndoorPosition?> resolve(String site, List<FilteredBeacon> s) async =>
      null;
  @override
  Future<PublishedRoute> route(
    NavigationTarget target,
    IndoorPosition o,
  ) async => PublishedRoute(
    siteId: 'site',
    modelVersionId: 'v',
    nodes: [
      const RouteNode('a', 'f', 'p', 0, 0),
      RouteNode(target.nodeId, 'f', 'p', 10, 0),
    ],
  );
}

class _Log implements NavigationSessionLog {
  final records = <(String, NavigationSession)>[];
  bool failing = false;
  @override
  Future<void> record(String account, NavigationSession session) async {
    if (failing) throw StateError('log');
    records.add((account, session));
  }
}

void main() {
  late DateTime now;
  late String? account;
  late _Log log;
  late IndoorNavigationCubit navigation;
  late NavigationSessionRecorder recorder;

  const target = NavigationTarget(
    siteId: 'site',
    nodeId: 'b',
    name: 'Consulta',
  );
  IndoorPosition at(String node, double x) => IndoorPosition(
    siteId: 'site',
    floorId: 'f',
    nodeId: node,
    modelVersionId: 'v',
    planVersionId: 'p',
    x: x,
    y: 0,
    observedAt: now,
    reliable: true,
    metersPerUnit: 1,
  );
  Future<void> tick([int seconds = 1]) async {
    await pumpEventQueue();
    now = now.add(Duration(seconds: seconds));
  }

  Future<void> begin() async {
    await navigation.start(target);
    await tick();
    await navigation.acceptPosition(at('a', 0));
    await tick(30);
  }

  setUp(() {
    now = start;
    account = 'ana';
    log = _Log();
    navigation = IndoorNavigationCubit(_Routes(), _Scan(), clock: () => now);
    recorder = NavigationSessionRecorder(
      log,
      account: () => account,
      clock: () => now,
    )..attach(navigation);
    addTearDown(() async {
      await navigation.close();
      await recorder.close();
    });
  });

  test('the trip starts with its first route and an id of the API', () async {
    await navigation.start(target);
    await tick();
    expect(log.records, isEmpty);

    await navigation.acceptPosition(at('a', 0));
    await tick();

    final (owner, session) = log.records.single;
    expect(owner, 'ana');
    expect(session.id, navigation.state.sessionId);
    expect(session.id, hasLength(36));
    expect(session.destinationNodeId, 'b');
    expect(session.finished, isFalse);
    expect(recorder.state.current!.id, session.id);
    expect(recorder.state.position!.nodeId, 'a');
  });

  test('a trip that was never located is not recorded', () async {
    await navigation.start(target);
    await tick();
    await navigation.stop();
    await tick();
    expect(log.records, isEmpty);
    expect(recorder.state.finished, isNull);
  });

  test('arriving by BLE finishes it once, even if it then stops', () async {
    await begin();
    await navigation.acceptPosition(at('b', 10));
    await tick();
    expect(navigation.state.arrived, isTrue);
    await navigation.stop();
    await tick();

    expect(log.records, hasLength(2));
    final session = log.records.last.$2;
    expect(session.arrived, isTrue);
    expect(session.events.last['metadata'], {
      'result': 'ARRIVED',
      'durationSeconds': 30,
    });
    expect(recorder.state.finished!.id, session.id);
  });

  test('arriving by confirmation finishes it', () async {
    await begin();
    navigation.confirmArrival();
    await tick();
    expect(log.records.last.$2.arrived, isTrue);
  });

  test('arriving in AR finishes it', () async {
    await begin();
    await navigation.acceptPosition(at('a', 0));
    navigation
      ..arOpened()
      ..arCalibrated()
      ..acceptArProgress('b', arrived: true);
    await tick();
    expect(navigation.state.arrived, isTrue);
    expect(log.records.last.$2.arrived, isTrue);
  });

  test('stopping before arriving cancels it and invites to rate', () async {
    await begin();
    await navigation.stop();
    await tick();
    final session = log.records.last.$2;
    expect(session.finished, isTrue);
    expect(session.arrived, isFalse);
    expect(recorder.state.current, isNull);
    expect(recorder.state.finished!.id, session.id);
  });

  test('a new destination finishes the previous trip', () async {
    await begin();
    await navigation.start(
      const NavigationTarget(siteId: 'site', nodeId: 'c', name: 'Rayos X'),
    );
    await tick();
    await navigation.acceptPosition(at('a', 0));
    await tick();
    expect(log.records.map((record) => record.$2.finished), [
      false,
      true,
      false,
    ]);
    expect(log.records.last.$2.destinationNodeId, 'c');
    expect(recorder.state.finished, isNull);
  });

  test('locating again keeps the same trip', () async {
    await begin();
    await navigation.relocate();
    await tick();
    await navigation.acceptPosition(at('a', 0));
    await tick();
    expect(log.records, hasLength(1));
  });

  test('signing out keeps the trip for its account and hides it', () async {
    await begin();
    account = null;
    await navigation.stop();
    await tick();
    expect(log.records.last.$1, 'ana');
    expect(log.records.last.$2.finished, isTrue);
    expect(recorder.state.finished, isNull);
  });

  test('dismissing hides the last trip', () async {
    await begin();
    await navigation.stop();
    await tick();
    recorder.dismiss();
    expect(recorder.state.finished, isNull);
  });

  test('a failing log never interrupts the trip', () async {
    log.failing = true;
    await begin();
    navigation.confirmArrival();
    await tick();
    expect(navigation.state.arrived, isTrue);
    expect(recorder.state.finished, isNotNull);
  });

  test('a lost position is not offered as a location', () async {
    await begin();
    now = now.add(const Duration(minutes: 1));
    navigation.tick();
    await tick();
    expect(recorder.state.position, isNull);
  });

  test('a clock that goes back does not give a negative duration', () {
    final session = trip(
      finished: false,
    ).finish(start.subtract(const Duration(seconds: 5)), arrived: false);
    expect(session.events.last['metadata'], {
      'result': 'CANCELLED',
      'durationSeconds': 0,
    });
  });
}
