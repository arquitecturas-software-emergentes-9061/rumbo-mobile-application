import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../communications/application/notification_center_cubit.dart';
import '../../../injections.dart';

class RumboShell extends StatelessWidget {
  const RumboShell({
    required this.navigationShell,
    this.notifications,
    this.guest = false,
    super.key,
  });

  final StatefulNavigationShell navigationShell;
  final bool guest;

  /// Notification center shared by the badge and the notifications tab.
  final NotificationCenterCubit? notifications;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<NotificationCenterCubit>(
      create: (_) {
        final cubit =
            notifications ?? serviceLocator<NotificationCenterCubit>();
        if (!guest) cubit.refresh();
        return cubit;
      },
      child: Scaffold(
        body: navigationShell,
        bottomNavigationBar:
            BlocSelector<NotificationCenterCubit, NotificationCenterState, int>(
              selector: (state) => state.unread,
              builder: (context, unread) => NavigationBar(
                selectedIndex: guest && navigationShell.currentIndex >= 3
                    ? 3
                    : navigationShell.currentIndex,
                onDestinationSelected: (index) =>
                    navigationShell.goBranch(guest && index == 3 ? 4 : index),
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
                  if (!guest)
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
