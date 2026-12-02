import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../domain/entities/indoor_navigation.dart';
import '../domain/entities/indoor_site_map.dart';
import '../domain/repositories/site_map_repository.dart';
import '../domain/repositories/speech_engine.dart';
import '../domain/services/voice_instruction_service.dart';
import 'indoor_navigation_cubit.dart';

class VoiceGuidanceState {
  const VoiceGuidanceState({
    this.preference,
    this.choice,
    this.preferenceFailed = false,
    this.availability,
    this.screenReader = false,
    this.instruction,
  });

  /// Saved by the visitor in the profile; `null` until it is known.
  final bool? preference;

  /// What the visitor chose for this trip.
  final bool? choice;
  final bool preferenceFailed;

  /// `null` until the engine is needed.
  final SpeechAvailability? availability;
  final bool screenReader;

  /// Last instruction of the trip.
  final String? instruction;

  /// Off unless the visitor asked for it.
  bool get enabled => choice ?? preference ?? false;

  /// With a screen reader the guidance is silent: two voices at once cannot
  /// be understood.
  bool get speaks =>
      enabled && !screenReader && availability == SpeechAvailability.ready;

  VoiceGuidanceState copy({
    bool? Function()? preference,
    bool? Function()? choice,
    bool? preferenceFailed,
    SpeechAvailability? Function()? availability,
    bool? screenReader,
    String? Function()? instruction,
  }) => VoiceGuidanceState(
    preference: preference == null ? this.preference : preference(),
    choice: choice == null ? this.choice : choice(),
    preferenceFailed: preferenceFailed ?? this.preferenceFailed,
    availability: availability == null ? this.availability : availability(),
    screenReader: screenReader ?? this.screenReader,
    instruction: instruction == null ? this.instruction : instruction(),
  );
}

/// Speaks the guidance of the trip (PR-325, PR-326). It only observes the
/// navigation: whatever happens to the voice, the trip goes on.
///
/// - One instruction at a time. A more urgent or equally urgent one replaces
///   the current one; a less urgent one waits, alone, and only while it is
///   still valid.
/// - Each milestone is said once.
class VoiceGuidanceService extends Cubit<VoiceGuidanceState> {
  VoiceGuidanceService(
    this.engine,
    this.screenReader, {
    required this.loadPreference,
    required Stream<bool> preferenceChanges,
    this.siteMaps,
    this.instructions = const VoiceInstructionService(),
    this.arTurnDelay = const Duration(milliseconds: 800),
    this.speechLimit = const Duration(seconds: 20),
  }) : super(VoiceGuidanceState(screenReader: screenReader.active)) {
    _subscriptions = [
      engine.events.listen(_onSpeech),
      screenReader.changes.listen(_onScreenReader),
      preferenceChanges.listen(_onPreference),
    ];
  }

  final SpeechEngine engine;
  final ScreenReader screenReader;
  final Future<bool> Function() loadPreference;
  final SiteMapRepository? siteMaps;
  final VoiceInstructionService instructions;

  /// An AR turn has to last this long: the phone moves while walking.
  final Duration arTurnDelay;

  /// An engine that never says it finished does not block the next one.
  final Duration speechLimit;

  late final List<StreamSubscription<Object>> _subscriptions;
  StreamSubscription<IndoorNavigationState>? _navigation;
  IndoorNavigationState _last = const IndoorNavigationState();
  IndoorSiteMap? _map;
  PublishedRoute? _route;
  int _node = -1, _trip = 0, _utterance = 0;
  bool _lost = false, _arrived = false, _preparing = false;
  VoiceInstruction? _current, _waiting, _latest;
  String? _currentId;
  Timer? _limit, _arTimer;
  RouteTurn _arTurn = RouteTurn.straight;

  void attach(IndoorNavigationCubit navigation) {
    unawaited(_navigation?.cancel());
    _navigation = navigation.stream.listen(_onNavigation);
  }

  /// Turns the voice on or off for this trip.
  void toggle() {
    emit(state.copy(choice: () => !state.enabled));
    _apply();
  }

  /// Looks for the voice again, after installing it or a failure.
  Future<void> retry() async {
    emit(state.copy(availability: () => null));
    await _prepare();
  }

  /// Turn that the AR guide is showing.
  void onArTurn(RouteTurn turn) {
    if (turn == _arTurn) return;
    _arTurn = turn;
    _arTimer?.cancel();
    if (turn == RouteTurn.straight) return;
    _arTimer = Timer(arTurnDelay, () {
      if (_last.mode != GuidanceMode.ar ||
          !_last.spatialReferenceReady ||
          _arrived) {
        return;
      }
      _say(
        VoiceInstruction(switch (turn) {
          RouteTurn.left => 'Gira a la izquierda.',
          RouteTurn.right => 'Gira a la derecha.',
          _ => 'Da media vuelta.',
        }, VoicePriority.turn),
      );
    });
  }

  void pauseArTurns() {
    _arTimer?.cancel();
    _arTurn = RouteTurn.straight;
    if (_waiting?.priority == VoicePriority.turn) _waiting = null;
    if (_latest?.priority == VoicePriority.turn) {
      _latest = null;
      emit(state.copy(instruction: () => null));
    }
  }

  void _onNavigation(IndoorNavigationState next) {
    final before = _last;
    _last = next;
    if (next.sessionId != before.sessionId) _newTrip(next);
    if (next.sessionId.isEmpty || _arrived) return;
    final previous = next.sessionId == before.sessionId
        ? before
        : const IndoorNavigationState();

    if (previous.mode == GuidanceMode.ar &&
        (next.mode != GuidanceMode.ar || !next.spatialReferenceReady)) {
      pauseArTurns();
    }
    if (next.arrived) {
      _arrived = true;
      _waiting = null;
      _arTimer?.cancel();
      _say(instructions.arrived(next.target!.name));
      return;
    }
    _onQuality(next);
    _onRoute(previous, next);
    if (previous.mode == GuidanceMode.ar &&
        next.mode == GuidanceMode.fallback &&
        !next.routeInvalid) {
      _say(
        const VoiceInstruction(
          'La guía con cámara se detuvo. Continúa en el mapa.',
          VoicePriority.info,
        ),
      );
    }
  }

  void _newTrip(IndoorNavigationState next) {
    _trip++;
    _route = null;
    _node = -1;
    _map = null;
    _lost = _arrived = false;
    _latest = null;
    _arTimer?.cancel();
    _arTurn = RouteTurn.straight;
    _silence();
    emit(
      VoiceGuidanceState(
        // A missing or failed voice is looked for again on the next trip.
        availability: switch (state.availability) {
          SpeechAvailability.ready ||
          SpeechAvailability.unsupported => state.availability,
          _ => null,
        },
        screenReader: state.screenReader,
      ),
    );
    if (next.sessionId.isEmpty) return;
    unawaited(_loadPreference(_trip));
    unawaited(_loadMap(_trip, next.target?.siteId));
  }

  Future<void> _loadPreference(int trip) async {
    bool? value;
    try {
      value = await loadPreference();
    } catch (_) {
      // Nobody expects a phone to speak in a clinic without asking for it.
    }
    // A change made meanwhile in the profile is newer.
    if (isClosed || trip != _trip || state.preference != null) return;
    emit(state.copy(preference: () => value, preferenceFailed: value == null));
    _apply();
  }

  Future<void> _loadMap(int trip, String? siteId) async {
    final repository = siteMaps;
    if (repository == null || siteId == null) return;
    try {
      final map = await repository.load(siteId);
      if (trip == _trip) _map = map;
    } catch (_) {
      // Floors are mentioned without their name.
    }
  }

  String? _floorName(String floorId, String planVersionId) =>
      _map?.floor(floorId, planVersionId)?.name;

  void _onQuality(IndoorNavigationState next) {
    if (next.quality == LocationQuality.signalLost ||
        next.quality == LocationQuality.error) {
      // Without a first position there is nothing to lose.
      if (_lost || next.position == null) return;
      _lost = true;
      _say(
        const VoiceInstruction(
          'Se perdió tu ubicación. Detente un momento.',
          VoicePriority.reroute,
        ),
      );
    } else if (next.quality == LocationQuality.located && _lost) {
      _lost = false;
      _say(const VoiceInstruction('Ubicación recuperada.', VoicePriority.info));
    }
  }

  void _onRoute(IndoorNavigationState previous, IndoorNavigationState next) {
    final route = next.route;
    final usable = !next.routeInvalid && !next.recalculating;
    final hadRoute = _route != null;
    if (route != null && usable && !identical(route, _route)) {
      final node = next.progress?.nodeIndex ?? 0;
      _route = route;
      _node = node;
      _waiting = null;
      _say(
        hadRoute
            ? instructions.rerouted(route, node, _floorName)
            : instructions.start(route, node, next.target!.name, _floorName),
      );
      return;
    }
    if (hadRoute && next.routeInvalid && !previous.routeInvalid) {
      _latest = null;
      _say(
        VoiceInstruction(
          next.recalculating
              ? 'Calculando una nueva ruta.'
              : next.position?.modelVersionId != _route!.modelVersionId
              ? 'El mapa cambió. Espera la nueva ruta.'
              : 'Te desviaste de la ruta. Espera la nueva indicación.',
          VoicePriority.reroute,
        ),
      );
    } else if (previous.recalculating &&
        !next.recalculating &&
        next.routeInvalid) {
      _say(
        const VoiceInstruction(
          'No se pudo calcular la ruta. Revisa la pantalla.',
          VoicePriority.reroute,
        ),
      );
    } else if (route != null && usable) {
      final node = next.progress?.nodeIndex ?? _node;
      if (node <= _node) return;
      _node = node;
      // What was waiting was about a node already left behind.
      _waiting = null;
      _say(
        instructions.atNode(
          route,
          node,
          _floorName,
          turns: next.mode != GuidanceMode.ar || !next.spatialReferenceReady,
        ),
      );
    }
  }

  void _onPreference(bool value) {
    emit(
      state.copy(
        preference: () => value,
        choice: () => null,
        preferenceFailed: false,
      ),
    );
    _apply();
  }

  void _onScreenReader(bool active) {
    emit(state.copy(screenReader: active));
    _apply();
  }

  /// After a change of the settings: be silent, or get ready and say where
  /// the visitor is.
  void _apply() {
    if (!state.enabled || state.screenReader) {
      _silence();
    } else if (state.speaks) {
      _repeat();
    } else {
      unawaited(_prepare());
    }
  }

  Future<void> _prepare() async {
    if (_preparing ||
        state.availability != null ||
        !state.enabled ||
        state.screenReader ||
        _last.sessionId.isEmpty) {
      return;
    }
    _preparing = true;
    SpeechAvailability availability;
    try {
      availability = await engine.prepare();
    } catch (_) {
      availability = SpeechAvailability.failed;
    }
    _preparing = false;
    if (isClosed) return;
    emit(state.copy(availability: () => availability));
    if (state.speaks) _repeat();
  }

  void _repeat() {
    final latest = _latest;
    if (latest != null && _current == null && _last.sessionId.isNotEmpty) {
      _speak(latest);
    }
  }

  void _say(VoiceInstruction? instruction) {
    if (instruction == null) return;
    _latest = instruction;
    emit(state.copy(instruction: () => instruction.text));
    if (!state.speaks) return;
    final current = _current;
    if (current != null &&
        instruction.priority.index < current.priority.index) {
      _waiting = instruction;
    } else {
      _waiting = null;
      _speak(instruction);
    }
  }

  void _speak(VoiceInstruction instruction) {
    final id = '${++_utterance}';
    _current = instruction;
    _currentId = id;
    _limit?.cancel();
    _limit = Timer(
      speechLimit,
      () => _onSpeech(SpeechEvent(id, SpeechResult.done)),
    );
    unawaited(
      engine.speak(id, instruction.text).catchError((Object _) {
        _onSpeech(SpeechEvent(id, SpeechResult.error));
      }),
    );
  }

  void _onSpeech(SpeechEvent event) {
    if (isClosed || event.id != _currentId) return;
    _limit?.cancel();
    _current = null;
    _currentId = null;
    final waiting = _waiting;
    _waiting = null;
    if (event.result == SpeechResult.error) {
      emit(state.copy(availability: () => SpeechAvailability.failed));
    } else if (event.result == SpeechResult.done &&
        waiting != null &&
        state.speaks) {
      _speak(waiting);
    }
  }

  void _silence() {
    _waiting = null;
    _limit?.cancel();
    if (_currentId == null) return;
    _current = null;
    _currentId = null;
    unawaited(engine.stop().catchError((Object _) {}));
  }

  @override
  Future<void> close() async {
    _arTimer?.cancel();
    _silence();
    await _navigation?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    return super.close();
  }
}
