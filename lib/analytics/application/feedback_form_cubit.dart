import 'package:flutter_bloc/flutter_bloc.dart';

import '../../shared/domain/uuid.dart';
import '../domain/feedback.dart';
import '../domain/navigation_session.dart';
import 'feedback_outbox.dart';

class FeedbackFormState {
  const FeedbackFormState({
    this.score,
    this.category,
    this.comment = '',
    this.shareLocation = false,
    this.consent = false,
    this.submitting = false,
    this.showErrors = false,
    this.outcome,
  });

  final int? score;
  final IncidentCategory? category;
  final String comment;
  final bool shareLocation, consent, submitting;

  /// Required fields are only marked after trying to send.
  final bool showErrors;
  final FeedbackOutcome? outcome;

  /// A comment or a location may say something about the visitor.
  bool get needsConsent => normalizeComment(comment) != null || shareLocation;
  bool get missingConsent => needsConsent && !consent;
  int get commentLength => normalizeComment(comment)?.length ?? 0;
  bool get commentTooLong => commentLength > maxCommentLength;

  /// The form is over: what was written is delivered or kept on the device.
  bool get done =>
      outcome != null &&
      outcome != FeedbackOutcome.full &&
      outcome != FeedbackOutcome.notStored;

  FeedbackFormState copy({
    int? score,
    IncidentCategory? category,
    String? comment,
    bool? shareLocation,
    bool? consent,
    bool? submitting,
    bool? showErrors,
    FeedbackOutcome? Function()? outcome,
  }) => FeedbackFormState(
    score: score ?? this.score,
    category: category ?? this.category,
    comment: comment ?? this.comment,
    shareLocation: shareLocation ?? this.shareLocation,
    consent: consent ?? this.consent,
    submitting: submitting ?? this.submitting,
    showErrors: showErrors ?? this.showErrors,
    outcome: outcome == null ? this.outcome : outcome(),
  );
}

/// Common part of the rating and report forms. The id is created with the
/// form, so every attempt sends the same one.
abstract class FeedbackFormCubit extends Cubit<FeedbackFormState> {
  FeedbackFormCubit(this.outbox, {String? id})
    : id = id ?? newUuid(),
      super(const FeedbackFormState());

  final FeedbackOutbox outbox;
  final String id;

  bool get complete;
  FeedbackSubmission build();

  void comment(String value) => emit(state.copy(comment: value));
  void consent(bool value) => emit(state.copy(consent: value));

  Future<void> submit() async {
    if (state.submitting || state.done) return;
    if (!complete || state.missingConsent || state.commentTooLong) {
      emit(state.copy(showErrors: true));
      return;
    }
    emit(state.copy(submitting: true, outcome: () => null));
    final outcome = await outbox.submit(build());
    if (!isClosed) {
      emit(state.copy(submitting: false, outcome: () => outcome));
    }
  }

  Future<void> sendWithoutLocation() async {
    if (state.submitting || state.outcome != FeedbackOutcome.invalidLocation) {
      return;
    }
    emit(state.copy(submitting: true));
    FeedbackOutcome outcome;
    try {
      outcome = await outbox.sendWithoutLocation(id);
    } catch (_) {
      outcome = FeedbackOutcome.invalidLocation;
    }
    if (!isClosed) {
      emit(state.copy(submitting: false, outcome: () => outcome));
    }
  }
}

/// Rating of a finished trip (PR-354).
class RatingFormCubit extends FeedbackFormCubit {
  RatingFormCubit(super.outbox, this.session, {super.id});

  final NavigationSession session;

  void score(int value) => emit(state.copy(score: value));

  @override
  bool get complete => state.score != null;

  @override
  FeedbackSubmission build() => FeedbackSubmission.rating(
    id: id,
    session: session,
    score: state.score!,
    comment: state.comment,
  );
}

/// Where and in which trip a problem is reported.
class IncidentContext {
  const IncidentContext({required this.siteId, this.session, this.location});
  final String siteId;
  final NavigationSession? session;

  /// `null` without a recent reliable position.
  final IncidentLocation? location;
}

/// Report of a problem on the way (PR-355).
class IncidentFormCubit extends FeedbackFormCubit {
  IncidentFormCubit(super.outbox, this.incident, {super.id});

  final IncidentContext incident;

  void category(IncidentCategory value) => emit(state.copy(category: value));
  void shareLocation(bool value) =>
      emit(state.copy(shareLocation: value && incident.location != null));

  @override
  bool get complete => state.category != null;

  @override
  FeedbackSubmission build() => FeedbackSubmission.incident(
    id: id,
    siteId: incident.siteId,
    category: state.category!,
    session: incident.session,
    location: state.shareLocation ? incident.location : null,
    comment: state.comment,
  );
}
