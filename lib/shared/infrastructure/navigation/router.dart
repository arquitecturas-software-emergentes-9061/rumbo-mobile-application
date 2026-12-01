import 'package:rumbo_mobile_application/communications/presentation/notifications_screen.dart';
import 'package:flutter/foundation.dart';
import '../../../analytics/application/feedback_form_cubit.dart';
import '../../../analytics/application/feedback_outbox.dart';
import '../../../analytics/domain/navigation_session.dart';
import '../../../analytics/presentation/incident_report_screen.dart';
import '../../../analytics/presentation/route_rating_screen.dart';
import 'dart:async';
import '../../../navigation/application/indoor_navigation_cubit.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:rumbo_mobile_application/injections.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/ble_diagnostics_screen.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_bloc.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_event.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/destination.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/destination/destination_detail_screen.dart';
import '../../../iam/application/session_facade.dart';
import '../../../iam/application/password_recovery_service.dart';
import '../../../iam/presentation/password_recovery_screen.dart';
import '../../../iam/presentation/auth_screens.dart';
import '../../../planning/presentation/published_models_screen.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/home/home_screen.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/route/route_screen.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/search/search_screen.dart';
import 'package:rumbo_mobile_application/profiles/presentation/views/profile/profile_screen.dart';
import 'package:rumbo_mobile_application/shared/presentation/widgets/rumbo_shell.dart';

GoRouter buildRouter(SessionFacade session) => GoRouter(
  initialLocation: '/session',
  refreshListenable: session,
  redirect: (context, route) {
    final state = session.state;
    final path = route.uri.path;
    if ((state is Unauthenticated || state is SessionExpired) &&
        serviceLocator.isRegistered<IndoorNavigationCubit>()) {
      final navigation = serviceLocator<IndoorNavigationCubit>();
      if (navigation.state.sessionId.isNotEmpty) {
        unawaited(navigation.stop().catchError((Object _) {}));
      }
    }
    if (state is SessionLoading || state is RetryableError) {
      return path == '/session' ? null : '/session';
    }
    if (state is SessionExpired) {
      return [
            '/sign-in',
            '/password-recovery',
            '/password-reset',
          ].contains(path)
          ? null
          : '/sign-in';
    }
    if (state is Unauthenticated) {
      return [
            '/welcome',
            '/sign-in',
            '/sign-up',
            '/password-recovery',
            '/password-reset',
          ].contains(path)
          ? null
          : '/welcome';
    }
    if (state is Authenticated) {
      if (path == '/developer/ble' && !kDebugMode && !session.isClinicAdmin) {
        return '/home';
      }
      if (!state.profileConfigured) {
        return path == '/profile' ? null : '/profile';
      }
      if (['/session', '/welcome', '/sign-in', '/sign-up'].contains(path)) {
        return '/home';
      }
    }
    return null;
  },
  routes: [
    GoRoute(
      path: '/password-recovery',
      builder: (_, state) => PasswordRecoveryScreen(
        key: const ValueKey('password-recovery'),
        recovery: serviceLocator<PasswordRecoveryService>(),
        initialEmail: state.extra is String
            ? state.extra as String
            : session.email,
      ),
    ),
    GoRoute(
      path: '/password-reset',
      builder: (_, _) => PasswordRecoveryScreen(
        key: const ValueKey('password-reset'),
        recovery: serviceLocator<PasswordRecoveryService>(),
        confirm: true,
      ),
    ),
    GoRoute(
      path: '/planning/maps',
      builder: (_, _) => const PublishedModelsScreen(),
    ),
    GoRoute(
      path: '/feedback/rating',
      redirect: (_, state) => state.extra is NavigationSession ? null : '/route',
      builder: (_, state) => RouteRatingScreen(
        outbox: serviceLocator<FeedbackOutbox>(),
        session: state.extra! as NavigationSession,
      ),
    ),
    GoRoute(
      path: '/feedback/incident',
      redirect: (_, state) => state.extra is IncidentContext ? null : '/route',
      builder: (_, state) => IncidentReportScreen(
        outbox: serviceLocator<FeedbackOutbox>(),
        incident: state.extra! as IncidentContext,
      ),
    ),
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
      GoRoute(
        path: '/developer/ble',
        builder: (context, state) => BlocProvider<BleDiagnosticsBloc>(
          create: (_) =>
              serviceLocator<BleDiagnosticsBloc>()
                ..add(const BleDiagnosticsStarted()),
          child: BleDiagnosticsScreen(canSaveSurvey: session.isClinicAdmin),
        ),
      ),
    GoRoute(
      path: '/session',
      builder: (_, _) => SessionGateScreen(session: session),
    ),
    GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
    GoRoute(
      path: '/sign-in',
      builder: (_, _) =>
          AuthScreen(key: const ValueKey('sign-in'), session: session),
    ),
    GoRoute(
      path: '/sign-up',
      builder: (_, _) => AuthScreen(
        key: const ValueKey('sign-up'),
        session: session,
        signUp: true,
      ),
    ),
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) =>
          RumboShell(navigationShell: navigationShell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/home',
              builder: (context, state) =>
                  HomeScreen(showSurveyTools: session.isClinicAdmin),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/search',
              builder: (context, state) => const SearchScreen(),
              routes: [
                GoRoute(
                  path: 'destination/:id',
                  builder: (context, state) => DestinationDetailScreen(
                    destination: state.extra is Destination
                        ? state.extra as Destination
                        : null,
                  ),
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/route',
              builder: (context, state) => RouteScreen(
                destination: state.extra is Destination
                    ? state.extra as Destination
                    : null,
              ),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/notifications',
              builder: (context, state) => const NotificationsScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/profile',
              builder: (context, state) => const ProfileScreen(),
            ),
          ],
        ),
      ],
    ),
  ],
);
