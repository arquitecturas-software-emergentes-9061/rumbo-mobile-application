import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../communications/application/notification_center_cubit.dart';
import '../../../injections.dart';

class RumboShell extends StatelessWidget {
  const RumboShell({
    required this.navigationShell,
    this.notifications,
    super.key,
  });

  final StatefulNavigationShell navigationShell;

  /// Notification center shared by the badge and the notifications tab.
  final NotificationCenterCubit? notifications;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<NotificationCenterCubit>(
      create: (_) =>
          (notifications ?? serviceLocator<NotificationCenterCubit>())
            ..refresh(),
      child: Scaffold(
        body: navigationShell,
        bottomNavigationBar:
            BlocSelector<NotificationCenterCubit, NotificationCenterState, int>(
              selector: (state) => state.unread,
              builder: (context, unread) => NavigationBar(
                selectedIndex: navigationShell.currentIndex,
                onDestinationSelected: navigationShell.goBranch,
                destinations: [
                  const NavigationDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home),
                    label: 'Inicio',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.search),
                    label: 'Buscar',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.alt_route),
                    label: 'Ruta',
                  ),
                  NavigationDestination(
                    icon: Badge(
                      isLabelVisible: unread > 0,
                      label: Text(unread > 99 ? '99+' : '$unread'),
                      child: const Icon(Icons.notifications_none),
                    ),
                    selectedIcon: Badge(
                      isLabelVisible: unread > 0,
                      label: Text(unread > 99 ? '99+' : '$unread'),
                      child: const Icon(Icons.notifications),
                    ),
                    label: 'Avisos',
                    tooltip: unread == 0
                        ? 'Notificaciones'
                        : 'Notificaciones, $unread sin leer',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.person_outline),
                    selectedIcon: Icon(Icons.person),
                    label: 'Perfil',
                  ),
                ],
              ),
            ),
      ),
    );
  }
}
