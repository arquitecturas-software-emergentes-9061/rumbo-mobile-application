import 'package:flutter/material.dart';

import '../domain/notification.dart';

/// Filters of the notification center (mockup mb12).
enum NotificationFilter { all, unread, system }

/// How each notification type is labelled and drawn.
class NotificationKind {
  const NotificationKind(this.label, this.icon, {this.system = false});
  final String label;
  final IconData icon;

  /// Account and service notices, as opposed to the operation of a site.
  final bool system;

  static NotificationKind of(String type) => switch (type) {
    'PASSWORD_CHANGED' => const NotificationKind(
      'Seguridad',
      Icons.lock_reset,
      system: true,
    ),
    'ACCOUNT_LOCKED' => const NotificationKind(
      'Seguridad',
      Icons.lock_outline,
      system: true,
    ),
    'WELCOME' => const NotificationKind(
      'Bienvenida',
      Icons.waving_hand_outlined,
      system: true,
    ),
    'SUBSCRIPTION_ACTIVATED' => const NotificationKind(
      'Suscripción',
      Icons.workspace_premium_outlined,
      system: true,
    ),
    'MAP_PUBLISHED' => const NotificationKind('Navegación', Icons.map_outlined),
    'INCIDENT_REPORTED' => const NotificationKind(
      'Incidencia',
      Icons.report_outlined,
    ),
    _ => const NotificationKind(
      'Aviso',
      Icons.notifications_none,
      system: true,
    ),
  };
}

bool matches(AppNotification item, NotificationFilter filter) =>
    switch (filter) {
      NotificationFilter.all => true,
      NotificationFilter.unread => !item.isRead,
      NotificationFilter.system => NotificationKind.of(item.type).system,
    };

/// Short age of a notification: "Ahora", "10 min", "2 h", "Ayer" or a date.
String relativeTime(DateTime at, DateTime now) {
  final local = at.toLocal(), today = now.toLocal();
  final elapsed = today.difference(local);
  if (elapsed.inMinutes < 1) return 'Ahora';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} min';
  final day = DateTime(local.year, local.month, local.day);
  final current = DateTime(today.year, today.month, today.day);
  final days = current.difference(day).inDays;
  if (days == 0) return '${elapsed.inHours} h';
  if (days == 1) return 'Ayer';
  return _date(local);
}

/// Section a notification belongs to when the list is grouped by date.
String daySection(DateTime at, DateTime now) {
  final local = at.toLocal(), today = now.toLocal();
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(local.year, local.month, local.day)).inDays;
  if (days <= 0) return 'Hoy';
  if (days == 1) return 'Ayer';
  if (days < 7) return 'Esta semana';
  return 'Anteriores';
}

String fullDate(DateTime at) {
  final local = at.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${_date(local)}, ${two(local.hour)}:${two(local.minute)}';
}

const _months = [
  'ene',
  'feb',
  'mar',
  'abr',
  'may',
  'jun',
  'jul',
  'ago',
  'set',
  'oct',
  'nov',
  'dic',
];

String _date(DateTime local) =>
    '${local.day} ${_months[local.month - 1]} ${local.year}';
