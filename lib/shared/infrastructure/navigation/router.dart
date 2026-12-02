import 'package:rumbo_mobile_application/communications/presentation/notifications_screen.dart';
import 'package:flutter/foundation.dart';
import '../../../analytics/application/feedback_form_cubit.dart';
import '../../../analytics/application/feedback_outbox.dart';
import '../../../analytics/domain/navigation_session.dart';
import '../../../analytics/presentation/incident_report_screen.dart';
import '../../../analytics/presentation/route_rating_screen.dart';
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../iam/application/authorized_client.dart';
import '../../../planning/domain/published_indoor_model.dart';
import '../../../planning/presentation/choose_site_screen.dart';
import '../config/api_configuration.dart';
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

GoRouter buildRouter(SessionFacade session) {
  PublishedSite? selectedSite;

  Future<bool> restoreNavigation(String owner) async {
    if (!serviceLocator.isRegistered<IndoorNavigationCubit>()) return false;
    final target = await serviceLocator<IndoorNavigationCubit>().restoreFor(
      owner,
    );
    if (target == null) return false;
    if (selectedSite?.id != target.siteId) {
      selectedSite = PublishedSite(id: target.siteId, name: 'Sede de la ruta');
    }
    return true;
  }

  Future<List<VisitorSite>> loadVisitorSites() async {
    final uri = serviceLocator<ApiConfiguration>().baseUrl.resolve(
      '/api/v1/visitor-sites',
    );
    final http.Response response = await serviceLocator<AuthorizedClient>()
        .get(uri)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError('El catálogo no está disponible.');
    }
    final rows = jsonDecode(utf8.decode(response.bodyBytes)) as List;
    return [
      for (final row in rows)
        (
          site: PublishedSite(
            id: row['id'] as String,
            name: row['name'] as String,
          ),
          clinicId: row['clinicId'] as String,
          clinicName: row['clinicName'] as String,
        ),
    ];
  }

  return GoRouter(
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
      if (state is Unauthenticated || state is SessionExpired) {
        selectedSite = null;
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
      if (state is GuestSession &&
          (path == '/notifications' || path.startsWith('/feedback/'))) {
        return '/sign-in';
      }
      if ((state is GuestSession || state is Authenticated) &&
          selectedSite == null &&
          (path.startsWith('/search') || path == '/planning/maps')) {
        return '/choose-site';
      }
      if (path == '/developer/ble' && !session.isClinicAdmin) return '/home';
      if (state is Authenticated) {
        if (['/session', '/welcome', '/sign-in', '/sign-up'].contains(path)) {
          final owner = session.userId;
          if (owner == null) return '/home';
          return restoreNavigation('account.$owner').then((restored) {
            if (session.state is! Authenticated || session.userId != owner) {
              return '/session';
            }
            if (restored) return '/route';
            selectedSite = null;
            return '/home';
          });
        }
      }
      final destination = route.extra;
      if (destination is Destination &&
          selectedSite != null &&
          destination.siteId != selectedSite!.id) {
        return '/home';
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
        builder: (_, _) => PublishedModelsScreen(site: selectedSite),
      ),
      GoRoute(
        path: '/feedback/rating',
        redirect: (_, state) =>
            state.extra is NavigationSession ? null : '/route',
        builder: (_, state) => RouteRatingScreen(
          outbox: serviceLocator<FeedbackOutbox>(),
          session: state.extra! as NavigationSession,
        ),
      ),
      GoRoute(
        path: '/feedback/incident',
        redirect: (_, state) =>
            state.extra is IncidentContext ? null : '/route',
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
            child: const BleDiagnosticsScreen(),
          ),
        ),
      GoRoute(
        path: '/session',
        builder: (_, _) => SessionGateScreen(session: session),
      ),
      GoRoute(
        path: '/choose-site',
        builder: (context, _) => ChooseSiteScreen(
          load: loadVisitorSites,
          onSelected: (site) async {
            if (site.id != selectedSite?.id &&
                serviceLocator.isRegistered<IndoorNavigationCubit>()) {
              await serviceLocator<IndoorNavigationCubit>().stop();
            }
            if (!context.mounted) return;
            selectedSite = site;
            context.go('/home');
          },
        ),
      ),
      GoRoute(
        path: '/welcome',
        builder: (context, _) => WelcomeScreen(
          onGuest: () async {
            session.continueAsGuest();
            final restored = await restoreNavigation('guest');
            if (context.mounted) {
              context.go(restored ? '/route' : '/choose-site');
            }
          },
        ),
      ),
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
        builder: (context, state, navigationShell) => RumboShell(
          navigationShell: navigationShell,
          guest: session.state is GuestSession,
        ),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => HomeScreen(
                  showSurveyTools: session.isClinicAdmin,
                  siteName: selectedSite?.name,
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/search',
                builder: (context, state) => SearchScreen(
                  key: ValueKey(selectedSite?.id),
                  siteId: selectedSite?.id,
                  siteName: selectedSite?.name,
                ),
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
                  guest: session.state is GuestSession,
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
                builder: (context, state) =>
                    ProfileScreen(guest: session.state is GuestSession),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
