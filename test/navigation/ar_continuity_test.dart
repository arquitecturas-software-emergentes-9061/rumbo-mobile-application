import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/navigation/application/indoor_navigation_cubit.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/ar_platform_bridge.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/navigation_ar_coordinator.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/route/indoor_navigation_view.dart';
import 'indoor_navigation_test.dart' show Scan, Repository, target;

class FakeAr extends ArPlatformBridge {
  final incoming = StreamController<Map<Object?, Object?>>.broadcast();
  final messages = <String, List<Object>>{};
  Object? openFailure;
  int opens = 0, suspends = 0;
  @override
  bool get isSupportedPlatform => true;
  @override
  Stream<Map<Object?, Object?>> get events => incoming.stream;
  @override
  Future<void> openNavigation(String destination) async {
    opens++;
    if (openFailure != null) throw openFailure!;
  }

  @override
  Future<void> send(String receiver, Object payload) async =>
      messages.putIfAbsent(receiver, () => []).add(payload);
  @override
  Future<void> updateHud(String status, int progress) async {}
  @override
  Future<void> suspend() async => suspends++;
}

final now = DateTime.utc(2026, 11, 29, 10);

/// One navigation session located on floor f with a route to b.
class Session {
  final scan = Scan();
  final repo = Repository();
  final ar = FakeAr();
  late final cubit = IndoorNavigationCubit(repo, scan, clock: () => now);
  late final coordinator = NavigationArCoordinator(cubit, ar);

  Future<void> locate({bool doorway = false}) async {
    repo.pending = Completer<PublishedRoute>()
      ..complete(
        PublishedRoute(
          siteId: 'site',
          modelVersionId: 'v',
          legKinds: doorway ? const ['CORRIDOR', 'DOORWAY'] : const [],
          nodes: const [
            RouteNode('a', 'f', 'p', 0, 0),
            RouteNode('m', 'f', 'p', 5, 0),
            RouteNode('b', 'f', 'p', 10, 5),
          ],
        ),
      );
    coordinator;
    await cubit.start(target);
    await cubit.acceptPosition(
      IndoorPosition(
        siteId: 'site',
        floorId: 'f',
        planVersionId: 'p',
        modelVersionId: 'v',
        nodeId: 'a',
        x: 0,
        y: 0,
        reliable: true,
        observedAt: now,
        metersPerUnit: .2,
      ),
    );
  }

  String get arSession =>
      (ar.messages['ReceiveRoute']!.last as Map)['sessionId'] as String;

  /// Opens AR and brings it to stable tracking.
  Future<void> openTracking(WidgetTester tester) async {
    await coordinator.open();
    event({'state': 'navigation_ready', 'reason': 'android_host'});
    await tester.pump();
    event({'state': 'route_accepted', 'reason': 'sessionId=$arSession'});
    event({'state': 'normal'});
    await tester.pump();
  }

  void event(Map<Object?, Object?> e) =>
      ar.incoming.add({'timestampUtc': now.toIso8601String(), ...e});

  Future<void> dispose() async {
    coordinator.dispose();
    await ar.incoming.close();
    await cubit.close();
    await scan.controller.close();
  }
}

void main() {
  testWidgets('a doorway completes automatically after the preceding segment', (
    tester,
  ) async {
    final s = Session();
    await s.locate(doorway: true);
    await s.openTracking(tester);
    expect(
      (s.ar.messages['ReceiveRoute']!.last as Map)['confirmArrivalAtDoor'],
      isNull,
    );
    s.event({
      'state': 'calibration_accepted',
      'reason': 'sessionId=${s.arSession}',
    });
    s.event({
      'state': 'arrived',
      'reason': 'sessionId=${s.arSession};activeNodeId=b',
    });
    await tester.pump();
    expect(s.cubit.state.arrived, isFalse);
    s.event({
      'state': 'segment_changed',
      'reason': 'sessionId=${s.arSession};activeNodeId=b',
    });
    s.event({
      'state': 'arrived',
      'reason': 'sessionId=${s.arSession};activeNodeId=b',
    });
    await tester.pump();
    expect(s.cubit.state.arrived, isTrue);
    await tester.runAsync(s.dispose);
  });

  testWidgets(
    'AR arrival remains visible after returning to 2D and losing BLE',
    (tester) async {
      final s = Session();
      await s.locate();
      await s.openTracking(tester);
      s.event({
        'state': 'calibration_accepted',
        'reason': 'sessionId=${s.arSession}',
      });
      await tester.pump();
      s.event({
        'state': 'segment_changed',
        'reason': 'sessionId=${s.arSession};activeNodeId=b',
      });
      s.event({
        'state': 'arrived',
        'reason': 'sessionId=${s.arSession};activeNodeId=b',
      });
      await tester.pump();
      s.cubit.tick();
      expect(s.cubit.state.arrived, isTrue);
      expect(s.cubit.state.mode, GuidanceMode.map);
      expect(s.cubit.state.message, 'Llegaste a Consulta.');
      await tester.runAsync(s.dispose);
    },
  );

  testWidgets('alignment requires Unity to confirm a matching route origin', (
    tester,
  ) async {
    final s = Session();
    await s.locate();
    await s.openTracking(tester);
    s.event({'state': 'align_heading'});
    await tester.pump();
    expect(s.ar.messages['ConfirmHeading'], isNull);
    s.event({
      'state': 'heading_alignment_ready',
      'reason': 'sessionId=${s.arSession}',
    });
    s.event({'state': 'align_heading'});
    await tester.pump();
    expect(s.ar.messages['ConfirmHeading'], ['']);
    s.event({
      'state': 'calibration_accepted',
      'reason': 'sessionId=${s.arSession}',
    });
    await tester.pump();
    expect(s.cubit.state.spatialReferenceReady, isTrue);
    await tester.runAsync(s.dispose);
  });

  testWidgets(
    'losing tracking pauses AR and continues in 2D after a grace period',
    (tester) async {
      final s = Session();
      await s.locate();
      await s.openTracking(tester);
      expect(s.cubit.state.mode, GuidanceMode.ar);
      s.event({'state': 'lost'});
      await tester.pump(const Duration(seconds: 1));
      expect(
        s.cubit.state.mode,
        GuidanceMode.ar,
        reason: 'short drops recover',
      );
      await tester.pump(const Duration(seconds: 2));
      expect(s.cubit.state.mode, GuidanceMode.fallback);
      expect(
        s.cubit.state.message,
        'Se perdió el seguimiento de la cámara. Continúa en 2D.',
      );
      expect(s.cubit.state.route, isNotNull);
      expect(s.ar.suspends, 1);
      await tester.runAsync(s.dispose);
    },
  );

  testWidgets('tracking that recovers in time keeps the AR guide', (
    tester,
  ) async {
    final s = Session();
    await s.locate();
    await s.openTracking(tester);
    s.cubit.arCalibrated();
    s.event({'state': 'limited'});
    await tester.pump(const Duration(seconds: 1));
    s.event({'state': 'normal'});
    await tester.pump(const Duration(seconds: 5));
    expect(s.cubit.state.mode, GuidanceMode.ar);
    expect(s.ar.suspends, 0);
    await tester.runAsync(s.dispose);
  });

  testWidgets('a camera that never tracked is not mistaken for a drop', (
    tester,
  ) async {
    final s = Session();
    await s.locate();
    await s.coordinator.open();
    s.event({'state': 'lost'});
    await tester.pump(const Duration(seconds: 3));
    expect(s.cubit.state.mode, GuidanceMode.ar);
    await tester.pump(const Duration(seconds: 16));
    expect(s.cubit.state.mode, GuidanceMode.fallback);
    expect(
      s.cubit.state.message,
      'La cámara no pudo iniciar el tracking. Continúa en 2D.',
    );
    await tester.runAsync(s.dispose);
  });

  for (final state in ['unsupported', 'permission_denied']) {
    testWidgets('AR $state keeps the same 2D session', (tester) async {
      final s = Session();
      await s.locate();
      final session = s.cubit.state.sessionId;
      await s.openTracking(tester);
      s.event({'state': state});
      await tester.pump();
      expect(s.cubit.state.mode, GuidanceMode.fallback);
      expect(
        s.cubit.state.message,
        'No se pudo activar la cámara. Continúa en 2D.',
      );
      expect(s.cubit.state.sessionId, session);
      expect(s.scan.starts, 1);
      await tester.runAsync(s.dispose);
    });
  }

  testWidgets('denied camera permission stays in Flutter with its reason', (
    tester,
  ) async {
    final s = Session();
    await s.locate();
    s.ar.openFailure = PlatformException(
      code: 'CAMERA_PERMISSION_REQUIRED',
      message: 'Permite el acceso a la cámara para usar la realidad aumentada.',
    );
    await s.coordinator.open();
    await tester.pump();
    expect(s.cubit.state.mode, GuidanceMode.fallback);
    expect(s.cubit.state.message, contains('Permite el acceso a la cámara'));
    expect(s.ar.suspends, 0);
    await tester.runAsync(s.dispose);
  });

  testWidgets('manual return to the map keeps route and progress', (
    tester,
  ) async {
    final s = Session();
    await s.locate();
    final route = s.cubit.state.route;
    await s.openTracking(tester);
    s.event({'state': 'show_map'});
    await tester.pump();
    expect(s.cubit.state.mode, GuidanceMode.fallback);
    expect(s.cubit.state.route, same(route));
    expect(s.cubit.state.target?.nodeId, 'b');
    expect(s.ar.suspends, 0, reason: 'Unity already closed itself');
    await tester.runAsync(s.dispose);
  });

  testWidgets(
    'retrying AR reuses the navigation session and ignores old AR events',
    (tester) async {
      final s = Session();
      await s.locate();
      final session = s.cubit.state.sessionId;
      await s.openTracking(tester);
      final first = s.arSession;
      s.event({'state': 'show_map'});
      await tester.pump();
      await s.cubit.start(target);
      expect(
        s.cubit.state.sessionId,
        session,
        reason: 'same target, same session',
      );
      await s.openTracking(tester);
      expect(s.ar.opens, 2);
      expect(s.arSession, isNot(first));
      expect(s.cubit.state.sessionId, session);
      expect(s.scan.starts, 1);
      s.event({'state': 'end_navigation', 'reason': 'sessionId=$first'});
      await tester.pump();
      expect(s.cubit.state.mode, GuidanceMode.ar, reason: 'stale AR session');
      expect(s.cubit.state.sessionId, session);
      await tester.runAsync(s.dispose);
    },
  );

  testWidgets('opening AR twice does not start a second presentation', (
    tester,
  ) async {
    final s = Session();
    await s.locate();
    await s.coordinator.open();
    await s.coordinator.open();
    expect(s.ar.opens, 1);
    await tester.pump(const Duration(seconds: 20));
    await tester.runAsync(s.dispose);
  });

  group('2D continuity view', () {
    Future<Session> showPaused(
      WidgetTester tester, {
      bool stable = true,
    }) async {
      final s = Session();
      await s.locate();
      if (!stable) {
        await s.cubit.acceptPosition(
          IndoorPosition(
            siteId: 'site',
            floorId: 'f',
            planVersionId: 'p',
            modelVersionId: 'v',
            nodeId: 'a',
            x: 0,
            y: 0,
            reliable: false,
            observedAt: now,
            metersPerUnit: .2,
          ),
        );
      }
      s.cubit.returnToMap(
        'Se perdió el tracking. Continúa en 2D.',
        fallback: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: IndoorNavigationView(navigation: s.cubit)),
        ),
      );
      return s;
    }

    testWidgets('announces the pause and keeps the journey on screen', (
      tester,
    ) async {
      final s = await showPaused(tester);
      expect(find.text('AR en pausa'), findsOneWidget);
      expect(find.text('Se perdió el tracking. Continúa en 2D.'), findsWidgets);
      expect(
        find.text('Se conservan tu destino y tu recorrido.'),
        findsOneWidget,
      );
      expect(find.text('Destino: Consulta'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(s.dispose);
    });
  });

  testWidgets('retry button explains when AR is not ready', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ArRetryButton(retry: true))),
    );
    expect(find.text('Reintentar AR'), findsOneWidget);
    expect(
      find.text('Disponible cuando el seguimiento sea estable.'),
      findsOneWidget,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ArRetryButton(retry: false, onPressed: () {})),
      ),
    );
    expect(find.text('Ver en AR'), findsOneWidget);
    expect(
      find.text('Disponible cuando el seguimiento sea estable.'),
      findsNothing,
    );
  });
}
