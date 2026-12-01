import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rumbo_mobile_application/analytics/application/feedback_form_cubit.dart';
import 'package:rumbo_mobile_application/analytics/application/navigation_session_recorder.dart';
import 'package:rumbo_mobile_application/analytics/domain/feedback.dart';
import 'package:rumbo_mobile_application/analytics/domain/navigation_session.dart';
import 'package:rumbo_mobile_application/analytics/presentation/incident_report_screen.dart';
import 'package:rumbo_mobile_application/analytics/presentation/route_feedback_panel.dart';
import 'package:rumbo_mobile_application/analytics/presentation/route_rating_screen.dart';
import 'package:rumbo_mobile_application/navigation/application/indoor_navigation_cubit.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';

import 'feedback_fixtures.dart';

class _Recorder extends NavigationSessionRecorder {
  _Recorder(super.log) : super(account: () => 'ana');
  void show(RecordedSessions value) => emit(value);
}

void main() {
  late Device device;
  setUp(() => device = Device());

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openRating(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: RouteRatingScreen(outbox: device.outbox, session: trip()),
    ),
  );

  Future<void> openReport(
    WidgetTester tester, {
    IncidentLocation? at = location,
  }) => tester.pumpWidget(
    MaterialApp(
      home: IncidentReportScreen(
        outbox: device.outbox,
        incident: IncidentContext(
          siteId: 'site',
          session: trip(finished: false),
          location: at,
        ),
      ),
    ),
  );

  final comment = find.byKey(const ValueKey('feedback-comment'));
  final sendRating = find.text('Enviar calificación');
  final sendReport = find.text('Enviar reporte');

  group('rating', () {
    testWidgets('the stars are required', (tester) async {
      await openRating(tester);
      await tap(tester, sendRating);
      expect(find.text('Elige de 1 a 5 estrellas.'), findsOneWidget);
      expect(device.api.calls, isEmpty);
    });

    testWidgets('only the stars need no consent', (tester) async {
      await openRating(tester);
      expect(find.byType(Checkbox), findsNothing);
      await tap(tester, find.byTooltip('4 estrellas'));
      await tap(tester, sendRating);

      final sent = device.api.bodies('navigation-ratings').single;
      expect(sent['score'], 4);
      expect(sent.containsKey('comment'), isFalse);
      expect(find.text('¡Gracias! Recibimos tu opinión.'), findsOneWidget);
    });

    testWidgets('a comment needs consent', (tester) async {
      await openRating(tester);
      await tap(tester, find.byTooltip('5 estrellas'));
      await tester.enterText(comment, 'Muy claro');
      await tester.pumpAndSettle();
      await tap(tester, sendRating);
      expect(
        find.text('Marca tu consentimiento o quita esos datos.'),
        findsOneWidget,
      );
      expect(device.api.calls, isEmpty);

      await tap(tester, find.byType(Checkbox));
      await tap(tester, sendRating);
      expect(
        device.api.bodies('navigation-ratings').single['comment'],
        'Muy claro',
      );
    });

    testWidgets('a blank comment is no comment', (tester) async {
      await openRating(tester);
      await tester.enterText(comment, '   ');
      await tester.pumpAndSettle();
      expect(find.byType(Checkbox), findsNothing);
    });

    testWidgets('the comment has at most 500 characters', (tester) async {
      await openRating(tester);
      await tap(tester, find.byTooltip('5 estrellas'));
      await tester.enterText(comment, 'a' * 501);
      await tester.pumpAndSettle();
      await tap(tester, find.byType(Checkbox));
      await tap(tester, sendRating);
      expect(
        find.text('El comentario admite hasta 500 caracteres.'),
        findsOneWidget,
      );
      expect(device.api.calls, isEmpty);

      await tester.enterText(comment, 'a' * 500);
      await tester.pumpAndSettle();
      await tap(tester, sendRating);
      expect(device.api.bodies('navigation-ratings'), hasLength(1));
    });

    testWidgets('a double tap sends one', (tester) async {
      final answer = Completer<http.Response>();
      device = Device();
      await openRating(tester);
      await tap(tester, find.byTooltip('5 estrellas'));
      device.api.answer = (_, _) => answer.future;
      await tester.tap(sendRating);
      await tester.tap(sendRating);
      await tester.pump();
      expect(find.text('Enviando…'), findsOneWidget);
      answer.complete(http.Response('{}', 201));
      await tester.pumpAndSettle();
      expect(device.api.bodies('navigation-ratings'), hasLength(1));
    });

    testWidgets('without network it says it was kept', (tester) async {
      device.api.offline();
      await openRating(tester);
      await tap(tester, find.byTooltip('3 estrellas'));
      await tap(tester, sendRating);
      expect(find.textContaining('Lo guardamos'), findsOneWidget);
      expect(device.outbox.items, hasLength(1));
    });

    testWidgets('if it cannot be stored the form is kept', (tester) async {
      device.storage.failing = true;
      await openRating(tester);
      await tap(tester, find.byTooltip('3 estrellas'));
      await tap(tester, sendRating);
      expect(find.textContaining('No se pudo guardar'), findsOneWidget);
      device.storage.failing = false;
      await tap(tester, sendRating);
      expect(device.api.bodies('navigation-ratings').single['score'], 3);
    });

    testWidgets('the stars are announced and reachable', (tester) async {
      final semantics = tester.ensureSemantics();
      await openRating(tester);
      await tap(tester, find.byTooltip('2 estrellas'));
      expect(find.byIcon(Icons.star), findsNWidgets(2));
      for (var value = 1; value <= 5; value++) {
        final label = value == 1 ? '1 estrella' : '$value estrellas';
        expect(find.byTooltip(label), findsOneWidget);
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });

    testWidgets('it fits a narrow screen with large text', (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openRating(tester);
      expect(tester.takeException(), isNull);
      await openReport(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('report', () {
    testWidgets('the category is required', (tester) async {
      await openReport(tester);
      await tap(tester, sendReport);
      expect(find.text('Elige el tipo de problema.'), findsOneWidget);
      expect(device.api.calls, isEmpty);
    });

    testWidgets('the location is not shared by default', (tester) async {
      await openReport(tester);
      await tap(tester, find.text('Camino bloqueado'));
      await tap(tester, sendReport);
      final sent = device.api.bodies('incident-reports').single;
      expect(sent['category'], 'BLOCKED_PATH');
      expect(sent['navigationSessionId'], 's1');
      expect(sent.keys, isNot(contains('x')));
    });

    testWidgets('sharing the location needs consent', (tester) async {
      await openReport(tester);
      await tap(tester, find.text('Barrera de accesibilidad'));
      await tap(tester, find.byType(Switch));
      await tap(tester, sendReport);
      expect(device.api.calls, isEmpty);
      await tap(tester, find.byType(Checkbox));
      await tap(tester, sendReport);
      expect(
        device.api.bodies('incident-reports').single,
        allOf(
          containsPair('floorId', 'f'),
          containsPair('nodeReference', 'a'),
          containsPair('x', 3.0),
          containsPair('y', 4.0),
        ),
      );
    });

    testWidgets('without a reliable location it cannot be shared', (
      tester,
    ) async {
      await openReport(tester, at: null);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('No hay una ubicación'), findsOneWidget);
    });

    testWidgets('a location out of the map can be removed', (tester) async {
      device.api.fail('incident-reports', 422, 'INVALID_FEEDBACK_LOCATION');
      await openReport(tester);
      await tap(tester, find.text('Otro problema'));
      await tap(tester, find.byType(Switch));
      await tap(tester, find.byType(Checkbox));
      await tap(tester, sendReport);
      device.api.online();
      await tap(tester, find.text('Enviar sin ubicación'));
      expect(find.text('¡Gracias! Recibimos tu opinión.'), findsOneWidget);
      final sent = device.api.bodies('incident-reports');
      expect(sent.first['id'], sent.last['id']);
      expect(sent.last.containsKey('x'), isFalse);
    });
  });

  group('panel', () {
    late _Recorder recorder;
    NavigationSession? rated;
    IncidentContext? reported;
    const going = IndoorNavigationState(
      sessionId: 's1',
      target: NavigationTarget(siteId: 'site', nodeId: 'b', name: 'Consulta'),
    );
    IndoorPosition position({String site = 'site'}) => IndoorPosition(
      siteId: site,
      floorId: 'f',
      nodeId: 'a',
      modelVersionId: 'v',
      planVersionId: 'p',
      x: 3,
      y: 4,
      observedAt: start,
      reliable: true,
    );

    Future<void> open(
      WidgetTester tester, {
      IndoorNavigationState navigation = const IndoorNavigationState(),
      RecordedSessions recorded = const RecordedSessions(),
      Duration later = Duration.zero,
    }) async {
      rated = null;
      reported = null;
      recorder = _Recorder(device.outbox)..show(recorded);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: RouteFeedbackPanel(
                navigation: navigation,
                recorder: recorder,
                outbox: device.outbox,
                onRate: (session) => rated = session,
                onReport: (incident) => reported = incident,
                clock: () => start.add(later),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('is empty without a trip', (tester) async {
      await open(tester);
      expect(find.byType(Card), findsNothing);
      expect(find.text('Reportar un problema'), findsNothing);
    });

    testWidgets('a problem can be reported during the trip', (tester) async {
      await open(
        tester,
        navigation: going,
        recorded: RecordedSessions(
          current: trip(finished: false),
          position: position(),
        ),
      );
      expect(find.text('Calificar recorrido'), findsNothing);
      await tap(tester, find.text('Reportar un problema'));
      expect(reported!.session!.id, 's1');
      expect(reported!.location!.x, 3);
    });

    testWidgets('it can be reported before having a route', (tester) async {
      await open(tester, navigation: going);
      await tap(tester, find.text('Reportar un problema'));
      expect(reported!.siteId, 'site');
      expect(reported!.session, isNull);
      expect(reported!.location, isNull);
    });

    for (final (name, at, later) in [
      ('an old position', position(), const Duration(minutes: 3)),
      ('one of another site', position(site: 'other'), Duration.zero),
    ]) {
      testWidgets('$name is not offered', (tester) async {
        await open(
          tester,
          navigation: going,
          recorded: RecordedSessions(position: at),
          later: later,
        );
        await tap(tester, find.text('Reportar un problema'));
        expect(reported!.location, isNull);
      });
    }

    testWidgets('a finished trip is rated or skipped', (tester) async {
      await open(tester, recorded: RecordedSessions(finished: trip()));
      await tap(tester, find.text('Calificar recorrido'));
      expect(rated!.id, 's1');
      await tap(tester, find.text('Omitir'));
      expect(find.text('Calificar recorrido'), findsNothing);
    });

    testWidgets('a rated trip is not offered again', (tester) async {
      await device.outbox.submit(rating());
      await open(tester, recorded: RecordedSessions(finished: trip()));
      expect(find.text('Calificar recorrido'), findsNothing);
      expect(find.textContaining('Gracias por calificar'), findsOneWidget);
    });

    testWidgets('a pending rating is acknowledged only after delivery', (
      tester,
    ) async {
      device.api.offline();
      await device.outbox.submit(rating());
      await open(tester, recorded: RecordedSessions(finished: trip()));
      expect(find.text('Calificación pendiente de envío.'), findsOneWidget);
      expect(find.textContaining('Gracias por calificar'), findsNothing);
      device.api.online();
      await tap(tester, find.text('Reintentar'));
      expect(find.textContaining('Gracias por calificar'), findsOneWidget);
    });

    testWidgets('a rejected rating can be discarded and entered again', (
      tester,
    ) async {
      device.api.fail('navigation-ratings', 400);
      await device.outbox.submit(rating());
      await open(tester, recorded: RecordedSessions(finished: trip()));
      expect(find.text('La calificación no se pudo enviar.'), findsOneWidget);
      expect(find.textContaining('Gracias por calificar'), findsNothing);
      await tap(tester, find.text('Descartar'));
      expect(find.text('Calificar recorrido'), findsOneWidget);
    });

    testWidgets('pending feedback is retried', (tester) async {
      device.api.offline();
      await device.outbox.submit(incident());
      await open(tester);
      expect(find.text('1 envío pendiente'), findsOneWidget);
      expect(find.text('Descartar'), findsNothing);
      device.api.online();
      await tap(tester, find.text('Reintentar'));
      expect(find.text('1 envío pendiente'), findsNothing);
    });

    testWidgets('opening the route delivers what was pending', (tester) async {
      device.api.offline();
      await device.outbox.submit(incident());
      device.api.online();
      await open(tester);
      expect(device.outbox.items, isEmpty);
    });

    testWidgets('rejected feedback can be discarded', (tester) async {
      device.api.fail('incident-reports', 400);
      await device.outbox.submit(incident());
      await open(tester);
      expect(find.textContaining('no pudo aceptarlo'), findsOneWidget);
      await tap(tester, find.text('Descartar'));
      expect(device.outbox.items, isEmpty);
    });
  });
}
