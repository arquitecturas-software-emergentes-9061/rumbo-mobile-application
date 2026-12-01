import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rumbo_mobile_application/analytics/application/feedback_form_cubit.dart';
import 'package:rumbo_mobile_application/analytics/application/feedback_outbox.dart';
import 'package:rumbo_mobile_application/analytics/application/navigation_session_recorder.dart';
import 'package:rumbo_mobile_application/analytics/presentation/incident_report_screen.dart';
import 'package:rumbo_mobile_application/analytics/presentation/route_feedback_panel.dart';
import 'package:rumbo_mobile_application/analytics/presentation/route_rating_screen.dart';
import 'package:rumbo_mobile_application/iam/application/session_facade.dart';
import 'package:rumbo_mobile_application/injections.dart';
import 'package:rumbo_mobile_application/navigation/application/indoor_navigation_cubit.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/shared/infrastructure/navigation/router.dart';

import 'feedback_fixtures.dart';

class _SignedIn extends SessionFacade {
  _SignedIn(super.repository) {
    state = const Authenticated(profileConfigured: true);
  }
  @override
  String? get userId => 'ana';
}

/// The real dependencies and routes of the app, without network or plugins.
void main() {
  testWidgets('the app records trips and opens the feedback forms', (
    tester,
  ) async {
    addTearDown(serviceLocator.reset);
    await setupDependencies();
    serviceLocator.allowReassignment = true;
    serviceLocator.registerSingleton<FlutterSecureStorage>(MemoryStorage());
    serviceLocator.registerSingleton<http.Client>(
      MockClient((_) async => http.Response('{}', 503)),
    );
    final session = _SignedIn(serviceLocator());
    serviceLocator.registerSingleton<SessionFacade>(session);

    final navigation = serviceLocator<IndoorNavigationCubit>();
    navigation.emit(
      IndoorNavigationState(
        sessionId: 's1',
        target: const NavigationTarget(
          siteId: 'site',
          nodeId: 'b',
          name: 'Consulta',
        ),
        route: PublishedRoute(
          siteId: 'site',
          modelVersionId: 'v',
          nodes: const [RouteNode('a', 'f', 'p', 0, 0)],
        ),
      ),
    );
    await tester.pump();
    final recorder = serviceLocator<NavigationSessionRecorder>();
    expect(recorder.state.current!.id, 's1');
    navigation.emit(const IndoorNavigationState());
    await tester.pump();
    expect(recorder.state.finished!.id, 's1');

    final router = buildRouter(session);
    const statusBar = 75.0;
    tester.view.padding = const FakeViewPadding(top: statusBar);
    addTearDown(tester.view.resetPadding);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.go('/route');
    await tester.pumpAndSettle();
    expect(find.text('Tu recorrido'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Tu recorrido')).dy,
      greaterThan(statusBar / tester.view.devicePixelRatio),
    );
    expect(find.byType(RouteFeedbackPanel), findsOneWidget);

    await tester.ensureVisible(find.text('Calificar recorrido'));
    await tester.tap(find.text('Calificar recorrido'));
    await tester.pumpAndSettle();
    expect(find.byType(RouteRatingScreen), findsOneWidget);
    expect(find.textContaining('Consulta'), findsWidgets);
    router.pop();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Reportar un problema'));
    await tester.tap(find.text('Reportar un problema'));
    await tester.pumpAndSettle();
    expect(find.byType(IncidentReportScreen), findsOneWidget);
    final screen = tester.widget<IncidentReportScreen>(
      find.byType(IncidentReportScreen),
    );
    expect(screen.incident, isA<IncidentContext>());
    expect(screen.incident.session!.id, 's1');
    expect(screen.outbox, same(serviceLocator<FeedbackOutbox>()));

    for (final path in ['/feedback/rating', '/feedback/incident']) {
      router.go(path);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/route');
    }
    await tester.pumpWidget(const SizedBox());
    router.dispose();
  });
}
