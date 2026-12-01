import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../navigation/application/indoor_navigation_cubit.dart';
import '../../navigation/application/navigation_session_closer.dart';
import '../../navigation/domain/entities/indoor_navigation.dart';
import '../domain/navigation_session.dart';

class RecordedSessions {
  const RecordedSessions({this.current, this.finished, this.position});

  /// Trip in progress, once it has a route.
  final NavigationSession? current;

  /// Last finished trip, until the visitor dismisses its feedback.
  final NavigationSession? finished;

  /// Last reliable position of the trip.
  final IndoorPosition? position;
}

/// Records the trips of the navigation for Analytics (PR-356). A trip starts
/// with its first route, so one that was never located is not counted, and it
/// finishes once: on arrival, or cancelled when it stops before.
class NavigationSessionRecorder extends Cubit<RecordedSessions> {
  NavigationSessionRecorder(
    this.log, {
    required this.account,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       super(const RecordedSessions()) {
    _closer = NavigationSessionCloser((_, ending) => _finish(ending));
  }

  final NavigationSessionLog log;

  /// Signed-in account, or `null`.
  final String? Function() account;
  final DateTime Function() _clock;
  late final NavigationSessionCloser _closer;
  StreamSubscription<IndoorNavigationState>? _navigation;
  String? _owner;

  void attach(IndoorNavigationCubit navigation) {
    unawaited(_navigation?.cancel());
    _navigation = navigation.stream.listen(_onNavigation);
  }

  /// Hides the feedback of the last trip.
  void dismiss() => emit(
    RecordedSessions(current: state.current, position: state.position),
  );

  void _onNavigation(IndoorNavigationState navigation) {
    final running = state.current;
    if (running != null && running.id != navigation.sessionId) {
      unawaited(_closer.close(running.id, NavigationEnding.cancelled));
    }
    // Signing out hides the feedback: it is not for the next account.
    final finished = account() == _owner ? state.finished : null;
    if (navigation.sessionId.isEmpty) {
      emit(RecordedSessions(finished: finished, position: state.position));
      return;
    }
    final position = navigation.position;
    final current = state.current ?? _start(navigation);
    emit(
      RecordedSessions(
        current: current,
        // A new trip replaces the feedback of the previous one.
        finished: current == null ? finished : null,
        position:
            position != null &&
                position.reliable &&
                navigation.quality == LocationQuality.located
            ? position
            : null,
      ),
    );
    if (current != null && navigation.arrived) {
      unawaited(_closer.close(current.id, NavigationEnding.arrived));
    }
  }

  NavigationSession? _start(IndoorNavigationState navigation) {
    final target = navigation.target;
    final owner = account();
    if (navigation.route == null ||
        target == null ||
        owner == null ||
        state.finished?.id == navigation.sessionId ||
        _closer.isClosed(navigation.sessionId)) {
      return null;
    }
    final session = NavigationSession(
      id: navigation.sessionId,
      siteId: target.siteId,
      destinationNodeId: target.nodeId,
      destinationName: target.name,
      startedAt: _clock(),
    );
    _owner = owner;
    unawaited(_record(owner, session));
    return session;
  }

  Future<void> _finish(NavigationEnding ending) async {
    final session = state.current?.finish(
      _clock(),
      arrived: ending == NavigationEnding.arrived,
    );
    final owner = _owner;
    if (session == null || owner == null) return;
    emit(
      RecordedSessions(
        finished: account() == owner ? session : null,
        position: state.position,
      ),
    );
    await _record(owner, session);
  }

  /// Telemetry never interrupts the trip.
  Future<void> _record(String owner, NavigationSession session) async {
    try {
      await log.record(owner, session);
    } catch (_) {
      // The trip goes on without it.
    }
  }

  @override
  Future<void> close() async {
    await _navigation?.cancel();
    return super.close();
  }
}
