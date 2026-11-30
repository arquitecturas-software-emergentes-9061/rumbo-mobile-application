import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../application/notification_center_cubit.dart';
import '../domain/notification.dart';
import 'notification_presentation.dart';

/// Notification center of the visitor (mockups mb12 and mb12b).
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({this.clock = DateTime.now, super.key});
  final DateTime Function() clock;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  NotificationFilter _filter = NotificationFilter.all;

  NotificationCenterCubit get _cubit => context.read<NotificationCenterCubit>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_cubit.state.loaded) _cubit.refresh();
    });
  }

  Future<void> _open(AppNotification item) async {
    if (!item.isRead) _cubit.markRead(item.id);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => NotificationDetail(notification: item),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<NotificationCenterCubit, NotificationCenterState>(
        builder: (context, state) {
          final theme = Theme.of(context);
          return Scaffold(
            appBar: AppBar(title: const Text('Notificaciones')),
            body: RefreshIndicator(
              onRefresh: _cubit.refresh,
              child: _body(context, state, theme),
            ),
          );
        },
      );

  Widget _body(
    BuildContext context,
    NotificationCenterState state,
    ThemeData theme,
  ) {
    if (!state.loaded && (state.loading || state.error == null)) {
      return ListView(
        children: [
          const SizedBox(height: 120),
          Semantics(
            label: 'Cargando notificaciones',
            liveRegion: true,
            child: const Center(child: CircularProgressIndicator()),
          ),
        ],
      );
    }
    if (state.sessionExpired) {
      return _Notice(
        icon: Icons.lock_clock_outlined,
        title: 'Tu sesión expiró',
        message: 'Inicia sesión de nuevo para ver tus notificaciones.',
        action: 'Iniciar sesión',
        onAction: () => context.go('/sign-in'),
      );
    }
    if (!state.loaded) {
      return _Notice(
        icon: Icons.cloud_off_outlined,
        title: 'No pudimos cargar tus notificaciones',
        message: state.error!,
        action: 'Reintentar',
        onAction: _cubit.refresh,
      );
    }
    final now = widget.clock();
    final visible = state.items
        .where((item) => matches(item, _filter))
        .toList();
    final children = <Widget>[
      if (state.items.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    state.unread == 0
                        ? 'Todo leído'
                        : state.unread == 1
                        ? '1 novedad'
                        : '${state.unread} novedades',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ),
              TextButton(
                onPressed: state.unread == 0 ? null : _cubit.markAllRead,
                child: const Text('Marcar todo como leído'),
              ),
            ],
          ),
        ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            for (final (filter, label) in [
              (NotificationFilter.all, 'Todas (${state.total})'),
              (NotificationFilter.unread, 'No leídas (${state.unread})'),
              (NotificationFilter.system, 'Sistema'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(label),
                  selected: _filter == filter,
                  onSelected: (_) => setState(() => _filter = filter),
                ),
              ),
          ],
        ),
      ),
      if (state.error != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Semantics(
            liveRegion: true,
            child: Card(
              color: theme.colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text(state.error!),
                subtitle: const Text('Mostramos lo último que cargamos.'),
                trailing: TextButton(
                  onPressed: _cubit.refresh,
                  child: const Text('Reintentar'),
                ),
              ),
            ),
          ),
        ),
      if (state.items.isEmpty)
        const _EmptyCenter()
      else if (visible.isEmpty)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _filter == NotificationFilter.unread
                ? 'No tienes notificaciones sin leer.'
                : 'No hay avisos del sistema.',
            textAlign: TextAlign.center,
          ),
        ),
      ..._grouped(visible, now, theme),
      if (state.hasMore && _filter == NotificationFilter.all)
        Padding(
          padding: const EdgeInsets.all(16),
          child: state.loadingMore
              ? const Center(child: CircularProgressIndicator())
              : OutlinedButton(
                  onPressed: _cubit.loadMore,
                  child: const Text('Cargar más'),
                ),
        ),
      const SizedBox(height: 24),
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: children,
    );
  }

  List<Widget> _grouped(
    List<AppNotification> items,
    DateTime now,
    ThemeData theme,
  ) {
    final widgets = <Widget>[];
    String? section;
    for (final item in items) {
      final current = daySection(item.createdAt, now);
      if (current != section) {
        section = current;
        widgets.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Semantics(
              header: true,
              child: Text(current, style: theme.textTheme.labelLarge),
            ),
          ),
        );
      }
      widgets.add(
        NotificationTile(
          notification: item,
          age: relativeTime(item.createdAt, now),
          onTap: () => _open(item),
          onMarkRead: item.isRead ? null : () => _cubit.markRead(item.id),
        ),
      );
    }
    return widgets;
  }
}

class NotificationTile extends StatelessWidget {
  const NotificationTile({
    required this.notification,
    required this.age,
    required this.onTap,
    this.onMarkRead,
    super.key,
  });
  final AppNotification notification;
  final String age;
  final VoidCallback onTap;
  final VoidCallback? onMarkRead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final kind = NotificationKind.of(notification.type);
    final unread = !notification.isRead;
    final high = notification.priority == NotificationPriority.high;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Semantics(
        button: true,
        label:
            '${unread ? 'No leída. ' : ''}${notification.title}. '
            '${notification.message}. $age',
        excludeSemantics: true,
        child: Material(
          color: unread ? scheme.surface : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Badge(
                    isLabelVisible: unread,
                    smallSize: 10,
                    backgroundColor: scheme.primary,
                    child: CircleAvatar(
                      radius: 22,
                      backgroundColor: high
                          ? scheme.errorContainer
                          : scheme.primaryContainer,
                      child: Icon(
                        kind.icon,
                        color: high ? scheme.error : scheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                notification.title,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: unread
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            Text(age, style: theme.textTheme.bodySmall),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          notification.message,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Chip(
                          label: Text(kind.label),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Más opciones',
                    onSelected: (_) => onMarkRead?.call(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'read',
                        enabled: onMarkRead != null,
                        child: const Text('Marcar como leída'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full text of a notification, opened from the list.
class NotificationDetail extends StatelessWidget {
  const NotificationDetail({required this.notification, super.key});
  final AppNotification notification;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = NotificationKind.of(notification.type);
    final action = switch (notification.type) {
      'MAP_PUBLISHED' => ('Ver mapa de la clínica', '/search'),
      'PASSWORD_CHANGED' ||
      'ACCOUNT_LOCKED' ||
      'WELCOME' => ('Ir a mi perfil', '/profile'),
      _ => null,
    };
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(kind.icon, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(kind.label, style: theme.textTheme.labelLarge),
              ],
            ),
            const SizedBox(height: 12),
            Text(notification.title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              fullDate(notification.createdAt),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Text(notification.message, style: theme.textTheme.bodyLarge),
            if (action != null) ...[
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    context.go(action.$2);
                  },
                  child: Text(action.$1),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyCenter extends StatelessWidget {
  const _EmptyCenter();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 40,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    child: Icon(
                      Icons.notifications_off_outlined,
                      size: 36,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('¡Estás al día!', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  const Text(
                    'Aún no tienes notificaciones. Aquí aparecerán los avisos '
                    'de rutas, las novedades de la clínica y los recordatorios.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () => context.go('/search'),
                    icon: const Icon(Icons.explore_outlined),
                    label: const Text('Ver mapa de la clínica'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text(
                '¿Quieres recibir avisos durante tu recorrido?',
              ),
              subtitle: const Text(
                'Revisa tus preferencias en Perfil para recibir los avisos a tiempo.',
              ),
              onTap: () => context.go('/profile'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
    required this.onAction,
  });
  final IconData icon;
  final String title, message, action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(32),
    children: [
      const SizedBox(height: 48),
      Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
      const SizedBox(height: 16),
      Semantics(
        liveRegion: true,
        child: Column(
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
      const SizedBox(height: 24),
      Center(
        child: FilledButton(onPressed: onAction, child: Text(action)),
      ),
    ],
  );
}
