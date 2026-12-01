/// One trip of the visitor, as Analytics records it. It is anonymous: nothing
/// here says who made it.
class NavigationSession {
  const NavigationSession({
    required this.id,
    required this.siteId,
    required this.destinationNodeId,
    required this.destinationName,
    required this.startedAt,
    this.finishedAt,
    this.arrived = false,
  });

  final String id, siteId, destinationNodeId;

  /// Only shown on this device; it is never sent.
  final String destinationName;
  final DateTime startedAt;
  final DateTime? finishedAt;
  final bool arrived;

  bool get finished => finishedAt != null;

  NavigationSession finish(DateTime at, {required bool arrived}) =>
      NavigationSession(
        id: id,
        siteId: siteId,
        destinationNodeId: destinationNodeId,
        destinationName: destinationName,
        startedAt: startedAt,
        finishedAt: at,
        arrived: arrived,
      );

  /// Events for the API. Only these two are sent: the metrics count them once
  /// per session, so sending them again after a lost answer changes nothing.
  List<Map<String, Object?>> get events => [
    {
      'navigationSessionId': id,
      'siteId': siteId,
      'eventType': 'NAVIGATION_STARTED',
      'occurredAt': startedAt.toUtc().toIso8601String(),
      'metadata': {'destinationNodeReference': destinationNodeId},
    },
    if (finishedAt case final end?)
      {
        'navigationSessionId': id,
        'siteId': siteId,
        'eventType': 'NAVIGATION_FINISHED',
        'occurredAt': end.toUtc().toIso8601String(),
        'metadata': {
          'result': arrived ? 'ARRIVED' : 'CANCELLED',
          'durationSeconds': end.isBefore(startedAt)
              ? 0
              : end.difference(startedAt).inSeconds,
        },
      },
  ];

  Map<String, Object?> toJson() => {
    'id': id,
    'siteId': siteId,
    'destinationNodeId': destinationNodeId,
    'destinationName': destinationName,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'finishedAt': finishedAt?.toUtc().toIso8601String(),
    'arrived': arrived,
  };

  factory NavigationSession.fromJson(Map<String, dynamic> json) =>
      NavigationSession(
        id: json['id'] as String,
        siteId: json['siteId'] as String,
        destinationNodeId: json['destinationNodeId'] as String,
        destinationName: json['destinationName'] as String,
        startedAt: DateTime.parse(json['startedAt'] as String),
        finishedAt: json['finishedAt'] == null
            ? null
            : DateTime.parse(json['finishedAt'] as String),
        arrived: json['arrived'] as bool,
      );
}

/// Receives the sessions as they start and finish. [account] is the one that
/// made the trip, which may have signed out by the time it finishes.
abstract interface class NavigationSessionLog {
  Future<void> record(String account, NavigationSession session);
}
