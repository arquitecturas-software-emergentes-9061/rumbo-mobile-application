import 'feedback.dart';
import 'navigation_session.dart';

enum FeedbackFailureKind {
  /// Without an answer: nothing else can be sent for now.
  offline,

  /// The session could not be renewed.
  sessionExpired,

  /// The API failed with this one; it may work later.
  unavailable,
  alreadyRated,

  /// The API does not know the events of the session.
  sessionUnknown,
  invalidLocation,
  rejected,
}

class FeedbackFailure implements Exception {
  const FeedbackFailure(this.kind);
  final FeedbackFailureKind kind;

  /// Nothing else can be sent until the connection or the session is back.
  bool get stopsDelivery =>
      kind == FeedbackFailureKind.offline ||
      kind == FeedbackFailureKind.sessionExpired;

  bool get temporary =>
      stopsDelivery || kind == FeedbackFailureKind.unavailable;
}

/// Analytics API. Every call throws [FeedbackFailure].
abstract interface class FeedbackRepository {
  Future<void> sendEvents(NavigationSession session);
  Future<void> send(FeedbackSubmission submission);
}

/// What an account has not delivered yet.
class OutboxContent {
  OutboxContent({
    Iterable<NavigationSession> sessions = const [],
    Iterable<FeedbackSubmission> feedback = const [],
  }) : sessions = List.unmodifiable(sessions),
       feedback = List.unmodifiable(feedback);
  final List<NavigationSession> sessions;
  final List<FeedbackSubmission> feedback;
}

/// Keeps the outbox of each account on the device.
abstract interface class FeedbackStore {
  Future<OutboxContent> read(String account);
  Future<void> write(String account, OutboxContent content);
}
