import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/feedback.dart';
import '../domain/feedback_repository.dart';
import '../domain/navigation_session.dart';

enum FeedbackOutcome {
  sent,
  pending,
  alreadyRated,
  invalidLocation,
  rejected,

  /// Nothing was stored: the outbox has no room.
  full,

  /// Nothing was stored: there is no session or the device could not keep it.
  notStored,
}

/// Delivers trips and feedback to Analytics (PR-356, PR-357).
///
/// - Everything is stored on the device before it is sent, and leaves it when
///   the API answers, so closing the app or losing the network loses nothing.
/// - Each account has its own outbox, sent only while that account is in.
/// - The events of a trip go before its feedback.
class FeedbackOutbox extends ChangeNotifier implements NavigationSessionLog {
  FeedbackOutbox(this.repository, this.store, {required this.account});

  static const maxFeedback = 20;

  /// Trips are telemetry: past this number the oldest one is dropped.
  static const maxSessions = 50;

  final FeedbackRepository repository;
  final FeedbackStore store;

  /// Signed-in account, or `null`.
  final String? Function() account;

  List<FeedbackSubmission> _items = const [];
  String? _itemsOwner;
  final Set<String> _rated = {};
  Future<void> _storing = Future.value();
  Future<void> _delivering = Future.value();

  /// Feedback of the signed-in account that was not delivered.
  List<FeedbackSubmission> get items =>
      _itemsOwner == account() ? _items : const [];

  /// Whether the API acknowledged the rating.
  bool rated(String sessionId) => _rated.contains(sessionId);

  FeedbackStatus? ratingStatus(String sessionId) =>
      _queuedRating(items, sessionId)?.status;

  FeedbackSubmission? _queuedRating(
    List<FeedbackSubmission> feedback,
    String sessionId,
  ) => feedback
      .where(
        (item) =>
            item.kind == FeedbackKind.rating && item.session?.id == sessionId,
      )
      .firstOrNull;

  @override
  Future<void> record(String account, NavigationSession session) async {
    await _update(account, (content) {
      final sessions = [
        ...content.sessions.where((item) => item.id != session.id),
        session,
      ];
      return OutboxContent(
        sessions: sessions.skip(
          sessions.length > maxSessions ? sessions.length - maxSessions : 0,
        ),
        feedback: content.feedback,
      );
    });
    await flush();
  }

  /// Stores [submission] and tries to deliver it.
  Future<FeedbackOutcome> submit(FeedbackSubmission submission) async {
    final owner = account();
    if (owner == null) return FeedbackOutcome.notStored;
    FeedbackOutcome? refused;
    try {
      await _update(owner, (content) {
        final sessionId = submission.session?.id;
        if (submission.kind == FeedbackKind.rating && sessionId != null) {
          refused = rated(sessionId)
              ? FeedbackOutcome.alreadyRated
              : switch (_queuedRating(content.feedback, sessionId)?.status) {
                  FeedbackStatus.pending => FeedbackOutcome.pending,
                  FeedbackStatus.invalidLocation =>
                    FeedbackOutcome.invalidLocation,
                  FeedbackStatus.rejected => FeedbackOutcome.rejected,
                  null => null,
                };
        }
        if (content.feedback.length >= maxFeedback) {
          refused ??= FeedbackOutcome.full;
        }
        if (refused != null) return content;
        return OutboxContent(
          sessions: content.sessions,
          feedback: [...content.feedback, submission],
        );
      });
    } catch (_) {
      return FeedbackOutcome.notStored;
    }
    return refused ?? await _deliver(submission.id);
  }

  /// Sends again, without its location, one the API did not accept with it.
  Future<FeedbackOutcome> sendWithoutLocation(String id) async {
    await _replace(id, (item) => item.withoutLocation());
    return _deliver(id);
  }

  /// Forgets one the API does not accept. A pending one is never forgotten.
  Future<void> discard(String id) => _replace(
    id,
    (item) => item.status == FeedbackStatus.pending ? item : null,
  );

  /// Loads the outbox of the signed-in account and delivers it. Deliveries
  /// run one after another.
  Future<void> flush() {
    final run = _delivering.then((_) => _flush());
    return _delivering = run.catchError((Object _) {});
  }

  Future<FeedbackOutcome> _deliver(String id) async {
    _outcomes.remove(id);
    await flush();
    return _outcomes.remove(id) ?? FeedbackOutcome.pending;
  }

  final Map<String, FeedbackOutcome> _outcomes = {};

  Future<void> _flush() async {
    final owner = account();
    if (owner == null) return;
    final content = await _update(owner, (content) => content);
    for (final session in content.sessions) {
      if (account() != owner) return;
      try {
        await repository.sendEvents(session);
      } on FeedbackFailure catch (failure) {
        if (failure.stopsDelivery) return;
        if (failure.temporary) continue;
      }
      // Unless it finished meanwhile: then its finish is still to be sent.
      await _update(
        owner,
        (content) => OutboxContent(
          sessions: content.sessions.where(
            (item) =>
                item.id != session.id || item.finished != session.finished,
          ),
          feedback: content.feedback,
        ),
      );
    }
    for (final item in content.feedback) {
      if (item.status != FeedbackStatus.pending) continue;
      if (account() != owner) return;
      try {
        await _send(item);
        await _settle(owner, item, FeedbackOutcome.sent, null);
      } on FeedbackFailure catch (failure) {
        if (failure.stopsDelivery) return;
        if (failure.temporary) continue;
        if (failure.kind == FeedbackFailureKind.alreadyRated) {
          await _settle(owner, item, FeedbackOutcome.alreadyRated, null);
        } else if (failure.kind == FeedbackFailureKind.invalidLocation &&
            item.hasLocation) {
          await _settle(
            owner,
            item,
            FeedbackOutcome.invalidLocation,
            item.withStatus(FeedbackStatus.invalidLocation),
          );
        } else {
          await _settle(
            owner,
            item,
            FeedbackOutcome.rejected,
            item.withStatus(FeedbackStatus.rejected),
          );
        }
      }
    }
  }

  /// If the API does not know the session, its events are sent once more.
  Future<void> _send(FeedbackSubmission item) async {
    try {
      await repository.send(item);
    } on FeedbackFailure catch (failure) {
      final session = item.session;
      if (failure.kind != FeedbackFailureKind.sessionUnknown ||
          session == null) {
        rethrow;
      }
      await repository.sendEvents(session);
      await repository.send(item);
    }
  }

  Future<void> _settle(
    String owner,
    FeedbackSubmission item,
    FeedbackOutcome outcome,
    FeedbackSubmission? left,
  ) async {
    final session = item.session;
    if (left == null && item.kind == FeedbackKind.rating && session != null) {
      _rated.add(session.id);
    }
    _outcomes[item.id] = outcome;
    await _change(owner, item.id, (_) => left);
  }

  Future<void> _replace(
    String id,
    FeedbackSubmission? Function(FeedbackSubmission item) change,
  ) async {
    final owner = account();
    if (owner != null) await _change(owner, id, change);
  }

  Future<void> _change(
    String owner,
    String id,
    FeedbackSubmission? Function(FeedbackSubmission item) change,
  ) => _update(
    owner,
    (content) => OutboxContent(
      sessions: content.sessions,
      feedback: [
        for (final item in content.feedback)
          if (item.id != id) item else ?change(item),
      ],
    ),
  );

  /// Changes the stored outbox. Changes run one after another, and a failed
  /// one does not block the next.
  Future<OutboxContent> _update(
    String owner,
    OutboxContent Function(OutboxContent content) change,
  ) {
    final run = _storing.then((_) async {
      final before = await store.read(owner);
      final after = change(before);
      if (!identical(before, after)) await store.write(owner, after);
      if (account() == owner) {
        _items = after.feedback;
        _itemsOwner = owner;
        notifyListeners();
      }
      return after;
    });
    _storing = run.then((_) {}, onError: (Object _) {});
    return run;
  }
}
