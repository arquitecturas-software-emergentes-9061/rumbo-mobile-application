import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:rumbo_mobile_application/communications/application/notification_center_cubit.dart';
import 'package:rumbo_mobile_application/communications/domain/notification.dart';
import 'package:rumbo_mobile_application/communications/domain/notification_repository.dart';
import 'package:rumbo_mobile_application/communications/presentation/notification_presentation.dart';
import 'package:rumbo_mobile_application/communications/presentation/notifications_screen.dart';
import 'package:rumbo_mobile_application/shared/presentation/widgets/rumbo_shell.dart';

final now = DateTime.utc(2026, 11, 29, 12);

AppNotification notice(
  String id,
  String type, {
  required Duration ago,
  bool read = false,
  String? title,
}) => AppNotification(
  id: id,
  type: type,
  channel: 'IN_APP',
  priority: type == 'INCIDENT_REPORTED'
      ? NotificationPriority.high
      : NotificationPriority.normal,
  title: title ?? 'Aviso $id',
  message: 'Mensaje de $id',
  createdAt: now.subtract(ago),
  readAt: read ? now.subtract(ago) : null,
);

/// In-memory notification center of one account.
class FakeNotifications implements NotificationRepository {
  FakeNotifications(this.items);
  final List<AppNotification> items;
  NotificationFailure? failure;
  Completer<void>? gate;
  int lists = 0;
  final reads = <String>[];

  @override
  Future<NotificationPage> list({
    bool unreadOnly = false,
    int page = 0,
    int size = 20,
  }) async {
    lists++;
    await gate?.future;
    if (failure != null) throw failure!;
    final slice = items.skip(page * size).take(size).toList();
    return NotificationPage(
      items: slice,
      page: page,
      size: size,
      total: items.length,
      unread: items.where((item) => !item.isRead).length,
    );
  }

  @override
  Future<AppNotification> markRead(String id) async {
    reads.add(id);
    final index = items.indexWhere((item) => item.id == id);
    items[index] = items[index].markedRead(now);
    return items[index];
  }

  @override
  Future<int> markAllRead() async {
    final count = items.where((item) => !item.isRead).length;
    for (var i = 0; i < items.length; i++) {
      items[i] = items[i].markedRead(now);
    }
    return count;
  }
}

List<AppNotification> sample() => [
  notice(
    'p',
    'PASSWORD_CHANGED',
    ago: const Duration(minutes: 10),
    title: 'Contraseña actualizada',
  ),
  notice(
    'm',
    'MAP_PUBLISHED',
    ago: const Duration(hours: 2),
    title: 'Mapa actualizado',
  ),
  notice(
    'w',
    'WELCOME',
    ago: const Duration(days: 1),
    read: true,
    title: 'Bienvenido a Rumbo',
  ),
];

final visited = <String>[];

Future<NotificationCenterCubit> showScreen(
  WidgetTester tester,
  FakeNotifications repository, {
  int pageSize = 20,
}) async {
  visited.clear();
  final cubit = NotificationCenterCubit(
    repository,
    pageSize: pageSize,
    clock: () => now,
  );
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => BlocProvider.value(
          value: cubit,
          child: NotificationsScreen(clock: () => now),
        ),
      ),
      for (final path in ['/search', '/profile', '/sign-in'])
        GoRoute(
          path: path,
          builder: (_, _) {
            visited.add(path);
            return Text('page $path');
          },
        ),
    ],
  );
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  await tester.pump();
  await tester.pump();
  addTearDown(cubit.close);
  return cubit;
}

void main() {
  group('labels', () {
    test('ages read like the mockup', () {
      expect(
        relativeTime(now.subtract(const Duration(seconds: 20)), now),
        'Ahora',
      );
      expect(
        relativeTime(now.subtract(const Duration(minutes: 10)), now),
        '10 min',
      );
      expect(relativeTime(now.subtract(const Duration(hours: 2)), now), '2 h');
      expect(relativeTime(now.subtract(const Duration(days: 1)), now), 'Ayer');
      expect(relativeTime(DateTime.utc(2026, 11, 2, 9), now), '2 nov 2026');
    });

    test('notifications are grouped by day', () {
      expect(daySection(now.subtract(const Duration(hours: 3)), now), 'Hoy');
      expect(daySection(now.subtract(const Duration(days: 1)), now), 'Ayer');
      expect(
        daySection(now.subtract(const Duration(days: 3)), now),
        'Esta semana',
      );
      expect(
        daySection(now.subtract(const Duration(days: 30)), now),
        'Anteriores',
      );
    });

    test('account notices count as system, site operations do not', () {
      expect(NotificationKind.of('PASSWORD_CHANGED').label, 'Seguridad');
      expect(NotificationKind.of('WELCOME').system, isTrue);
      expect(NotificationKind.of('MAP_PUBLISHED').system, isFalse);
      expect(NotificationKind.of('INCIDENT_REPORTED').system, isFalse);
      expect(NotificationKind.of('SOMETHING_NEW').label, 'Aviso');
    });
  });

  testWidgets('shows a loading state, then the list by date', (tester) async {
    final repository = FakeNotifications(sample())..gate = Completer();
    final semantics = tester.ensureSemantics();
    await showScreen(tester, repository);
    expect(find.bySemanticsLabel('Cargando notificaciones'), findsOneWidget);
    repository.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('2 novedades'), findsOneWidget);
    expect(find.text('Todas (3)'), findsOneWidget);
    expect(find.text('No leídas (2)'), findsOneWidget);
    expect(find.text('Hoy'), findsOneWidget);
    expect(find.text('Ayer'), findsWidgets);
    expect(find.text('Contraseña actualizada'), findsOneWidget);
    expect(find.text('10 min'), findsOneWidget);
    expect(find.text('Seguridad'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Contraseña actualizada')).dy,
      lessThan(tester.getTopLeft(find.text('Bienvenido a Rumbo')).dy),
    );
    expect(
      find.bySemanticsLabel(RegExp('^No leída. Contraseña actualizada')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('filters unread and system notices', (tester) async {
    await showScreen(tester, FakeNotifications(sample()));
    await tester.tap(find.text('No leídas (2)'));
    await tester.pump();
    expect(find.text('Bienvenido a Rumbo'), findsNothing);
    expect(find.text('Mapa actualizado'), findsOneWidget);
    await tester.tap(find.text('Sistema'));
    await tester.pump();
    expect(find.text('Mapa actualizado'), findsNothing);
    expect(find.text('Contraseña actualizada'), findsOneWidget);
    expect(find.text('Bienvenido a Rumbo'), findsOneWidget);
  });

  testWidgets('opening a notification shows it and marks it read', (
    tester,
  ) async {
    final repository = FakeNotifications(sample());
    final cubit = await showScreen(tester, repository);
    await tester.tap(find.text('Mapa actualizado'));
    await tester.pumpAndSettle();
    expect(find.text('Mensaje de m'), findsWidgets);
    expect(find.text('Ver mapa de la clínica'), findsOneWidget);
    expect(repository.reads, ['m']);
    expect(cubit.state.unread, 1);
    await tester.tap(find.text('Ver mapa de la clínica'));
    await tester.pumpAndSettle();
    expect(visited, ['/search']);
  });

  testWidgets('marks one notification read from its menu, keeping the list', (
    tester,
  ) async {
    final repository = FakeNotifications(sample());
    await showScreen(tester, repository);
    await tester.tap(find.byTooltip('Más opciones').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marcar como leída'));
    await tester.pumpAndSettle();
    expect(repository.reads, ['p']);
    expect(find.text('1 novedad'), findsOneWidget);
    expect(find.text('Contraseña actualizada'), findsOneWidget);
  });

  testWidgets('marks everything read', (tester) async {
    await showScreen(tester, FakeNotifications(sample()));
    await tester.tap(find.text('Marcar todo como leído'));
    await tester.pumpAndSettle();
    expect(find.text('Todo leído'), findsOneWidget);
    expect(find.text('No leídas (0)'), findsOneWidget);
    final button = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Marcar todo como leído'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('an empty center invites to explore the clinic', (tester) async {
    await showScreen(tester, FakeNotifications([]));
    expect(find.text('¡Estás al día!'), findsOneWidget);
    expect(find.text('Todas (0)'), findsOneWidget);
    expect(find.text('Marcar todo como leído'), findsNothing);
    await tester.tap(find.text('Ver mapa de la clínica'));
    await tester.pumpAndSettle();
    expect(visited, ['/search']);
  });

  testWidgets('a failed first load explains it and retries', (tester) async {
    final repository = FakeNotifications(sample())
      ..failure = const NotificationFailure(
        'No pudimos conectar con el servidor.',
      );
    await showScreen(tester, repository);
    expect(find.text('No pudimos cargar tus notificaciones'), findsOneWidget);
    expect(find.text('No pudimos conectar con el servidor.'), findsOneWidget);
    repository.failure = null;
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('Contraseña actualizada'), findsOneWidget);
  });

  testWidgets('a failed refresh keeps the loaded list', (tester) async {
    final repository = FakeNotifications(sample());
    final cubit = await showScreen(tester, repository);
    repository.failure = const NotificationFailure('Sin conexión.');
    await cubit.refresh();
    await tester.pump();
    expect(find.text('Sin conexión.'), findsOneWidget);
    expect(find.text('Mostramos lo último que cargamos.'), findsOneWidget);
    expect(find.text('Contraseña actualizada'), findsOneWidget);
  });

  testWidgets('an expired session asks to sign in again', (tester) async {
    final repository = FakeNotifications(sample())
      ..failure = const NotificationFailure(
        'Tu sesión expiró.',
        sessionExpired: true,
      );
    await showScreen(tester, repository);
    expect(find.text('Tu sesión expiró'), findsOneWidget);
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();
    expect(visited, ['/sign-in']);
  });

  testWidgets('loads older notifications on demand', (tester) async {
    final items = [
      for (var i = 0; i < 3; i++)
        notice('n$i', 'WELCOME', ago: Duration(hours: i + 1)),
    ];
    await showScreen(tester, FakeNotifications(items), pageSize: 2);
    expect(find.text('Aviso n2'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Cargar más'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Cargar más'));
    await tester.pumpAndSettle();
    expect(find.text('Aviso n2'), findsOneWidget);
    expect(find.text('Cargar más'), findsNothing);
  });

  testWidgets('the navigation bar shows the unread badge', (tester) async {
    final cubit = NotificationCenterCubit(
      FakeNotifications(sample()),
      clock: () => now,
    );
    final router = GoRouter(
      initialLocation: '/a',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) =>
              RumboShell(navigationShell: shell, notifications: cubit),
          branches: [
            for (final path in ['/a', '/b', '/c', '/d', '/e'])
              StatefulShellBranch(
                routes: [GoRoute(path: path, builder: (_, _) => Text(path))],
              ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('Avisos'), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    await cubit.markAllRead();
    await tester.pumpAndSettle();
    expect(find.text('2'), findsNothing);
  });
}
