import 'navigation_session.dart';

/// Longest comment the API accepts.
const maxCommentLength = 500;

/// Kinds of problem the API knows, with the text the visitor reads.
enum IncidentCategory {
  blockedPath('BLOCKED_PATH', 'Camino bloqueado'),
  wrongDirections('WRONG_DIRECTIONS', 'Indicaciones equivocadas'),
  mapMismatch('MAP_MISMATCH', 'El mapa no coincide con el lugar'),
  signalLost('SIGNAL_LOST', 'Se perdió mi ubicación'),
  accessibilityBarrier('ACCESSIBILITY_BARRIER', 'Barrera de accesibilidad'),
  other('OTHER', 'Otro problema');

  const IncidentCategory(this.code, this.label);
  final String code, label;
}

class IncidentLocation {
  const IncidentLocation({
    required this.floorId,
    required this.nodeId,
    required this.x,
    required this.y,
  });
  final String floorId, nodeId;
  final double x, y;
}

enum FeedbackKind {
  rating('navigation-ratings'),
  incident('incident-reports');

  const FeedbackKind(this.path);

  /// Resource of the API.
  final String path;
}

enum FeedbackStatus {
  /// Not confirmed by the API yet: it is sent again with the same id.
  pending,

  /// The API does not accept its location: it can be sent without it.
  invalidLocation,

  /// The API does not accept it: sending it again would not change that.
  rejected,
}

/// A rating or report on its way to the API. Its id is created once, so the
/// API recognizes a repeated delivery.
class FeedbackSubmission {
  const FeedbackSubmission({
    required this.kind,
    required this.body,
    this.session,
    this.status = FeedbackStatus.pending,
  });

  factory FeedbackSubmission.rating({
    required String id,
    required NavigationSession session,
    required int score,
    String? comment,
  }) {
    if (score < 1 || score > 5) throw ArgumentError.value(score, 'score');
    return FeedbackSubmission(
      kind: FeedbackKind.rating,
      session: session,
      body: {
        'id': id,
        'navigationSessionId': session.id,
        'siteId': session.siteId,
        'destinationNodeReference': session.destinationNodeId,
        'score': score,
        'comment': ?normalizeComment(comment),
      },
    );
  }

  factory FeedbackSubmission.incident({
    required String id,
    required String siteId,
    required IncidentCategory category,
    NavigationSession? session,
    IncidentLocation? location,
    String? comment,
  }) => FeedbackSubmission(
    kind: FeedbackKind.incident,
    session: session,
    body: {
      'id': id,
      'siteId': siteId,
      'category': category.code,
      'navigationSessionId': ?session?.id,
      if (location != null) ...{
        'floorId': location.floorId,
        'nodeReference': location.nodeId,
        'x': location.x,
        'y': location.y,
      },
      'comment': ?normalizeComment(comment),
    },
  );

  static const _locationFields = [
    'destinationNodeReference',
    'floorId',
    'nodeReference',
    'x',
    'y',
  ];

  final FeedbackKind kind;
  final Map<String, Object?> body;
  final NavigationSession? session;
  final FeedbackStatus status;

  String get id => body['id']! as String;
  bool get hasLocation => _locationFields.any(body.containsKey);

  FeedbackSubmission withStatus(FeedbackStatus status) => FeedbackSubmission(
    kind: kind,
    body: body,
    session: session,
    status: status,
  );

  /// The same submission, ready to be sent without its location.
  FeedbackSubmission withoutLocation() => FeedbackSubmission(
    kind: kind,
    session: session,
    body: {
      for (final entry in body.entries)
        if (!_locationFields.contains(entry.key)) entry.key: entry.value,
    },
  );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'body': body,
    'session': session?.toJson(),
    'status': status.name,
  };

  factory FeedbackSubmission.fromJson(Map<String, dynamic> json) =>
      FeedbackSubmission(
        kind: FeedbackKind.values.byName(json['kind'] as String),
        body: Map<String, Object?>.from(json['body'] as Map),
        session: json['session'] == null
            ? null
            : NavigationSession.fromJson(
                Map<String, dynamic>.from(json['session'] as Map),
              ),
        status: FeedbackStatus.values.byName(json['status'] as String),
      );
}

/// Trimmed comment without characters the API cannot store, or `null` if it
/// is blank.
String? normalizeComment(String? comment) {
  final text = comment?.replaceAll('\u0000', '').trim() ?? '';
  return text.isEmpty ? null : text;
}
