import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../shared/domain/uuid.dart';
import '../domain/entities/beacon_identifier.dart';
import '../domain/entities/ble_scan_event.dart';
import '../domain/entities/indoor_navigation.dart';
import '../domain/entities/indoor_site_map.dart';
import '../domain/repositories/indoor_navigation_repository.dart';
import '../domain/repositories/navigation_checkpoint_store.dart';
import '../domain/services/rssi_window_service.dart';
import '../domain/services/arrival_detection_service.dart';
import '../domain/services/route_tracking_service.dart';
import 'navigation_scan_service.dart';

class IndoorNavigationState {
  const IndoorNavigationState({
    this.sessionId = '',
    this.target,
    this.quality = LocationQuality.searching,
    this.position,
    this.route,
    this.progress,
    this.mode = GuidanceMode.map,
    this.message = 'Busca tu ubicación para comenzar.',
    this.fallbackReason = '',
    this.recalculating = false,
    this.routeInvalid = false,
    this.spatialReferenceReady = false,
  });
  final String sessionId, message, fallbackReason;
  final NavigationTarget? target;
  final LocationQuality quality;
  final IndoorPosition? position;
  final PublishedRoute? route;
  final RouteProgress? progress;
  final GuidanceMode mode;
  final bool recalculating, routeInvalid, spatialReferenceReady;
  bool get arrived => progress?.fraction == 1;
  bool get canConfirmArrival {
    final nodes = route?.nodes;
    final reached = progress?.nodeIndex;
    return !arrived &&
        !routeInvalid &&
        !recalculating &&
        nodes != null &&
        reached != null &&
        position != null &&
        reached >= nodes.length - 3 &&
        nodes[reached].floorId == nodes.last.floorId;
  }

  bool get canGuide =>
      quality == LocationQuality.located && route != null && !routeInvalid;
  IndoorNavigationState copy({
    String? sessionId,
    NavigationTarget? target,
    LocationQuality? quality,
    IndoorPosition? position,
    PublishedRoute? route,
    RouteProgress? progress,
    GuidanceMode? mode,
    String? message,
    String? fallbackReason,
    bool? recalculating,
    bool? routeInvalid,
    bool? spatialReferenceReady,
  }) => IndoorNavigationState(
    sessionId: sessionId ?? this.sessionId,
    target: target ?? this.target,
    quality: quality ?? this.quality,
    position: position ?? this.position,
    route: route ?? this.route,
    progress: progress ?? this.progress,
    mode: mode ?? this.mode,
    message: message ?? this.message,
    fallbackReason: fallbackReason ?? this.fallbackReason,
    recalculating: recalculating ?? this.recalculating,
    routeInvalid: routeInvalid ?? this.routeInvalid,
    spatialReferenceReady: spatialReferenceReady ?? this.spatialReferenceReady,
  );
}

/// One session survives changes between Flutter map and Unity activities.
class IndoorNavigationCubit extends Cubit<IndoorNavigationState> {
  static const manualOriginLifetime = Duration(seconds: 90);
  IndoorNavigationCubit(
    this.repository,
    this.scanner, {
    RssiWindowService? filter,
    DeviationService? deviation,
    DateTime Function()? clock,
    this.cooldown = const Duration(seconds: 15),
    this.fixLifetime = const Duration(seconds: 12),
    this.checkpoints,
    this.guestPreferences,
  }) : filter = filter ?? RssiWindowService(window: const Duration(seconds: 5)),
       deviation = deviation ?? DeviationService(),
       clock = clock ?? DateTime.now,
       super(const IndoorNavigationState());
  final IndoorNavigationRepository repository;
  final NavigationScanService scanner;
  final RssiWindowService filter;
  final DeviationService deviation;
  final DateTime Function() clock;
  final Duration cooldown, fixLifetime;
  final NavigationCheckpointStore? checkpoints;
  final Future<MobilityPreferences?> Function()? guestPreferences;
  String? _checkpointOwner;
  Future<void>? _checkpointWrite;
  final _tracker = RouteTrackingService();
  final _doorArrival = ArrivalDetectionService();
  StreamSubscription<BleScanEvent>? _ble;
  Timer? _timer;
  Set<BeaconIdentifier> _inventory = {};
  int _generation = 0, _routeRequest = 0;
  bool _resolving = false, _starting = false;
  bool _manualOriginUsedInAr = false;
  DateTime? _lastResolution, _lastRouteRequest, _lastArEvent;

  Future<NavigationTarget?> restoreFor(String owner) async {
    final store = checkpoints;
    if (store == null || isClosed) return null;
    if (_checkpointOwner == owner) return state.target;
    if (state.sessionId.isNotEmpty) await stop();
    if (isClosed) return null;
    _checkpointOwner = owner;
    final generation = ++_generation;
    try {
      await _checkpointWrite;
      final saved = await store.read(owner);
      if (saved == null || isClosed || generation != _generation) return null;
      final index = saved.reachedIndex;
      emit(
        IndoorNavigationState(
          sessionId: saved.sessionId,
          target: saved.target,
          route: saved.route,
          progress: RouteProgress(
            index,
            index,
            index / (saved.route.nodes.length - 1),
            false,
          ),
          message:
              'Retomamos tu recorrido en 2D. Confirma tu ubicación para volver a usar AR.',
        ),
      );
      _starting = true;
      unawaited(_startScanner(saved.target, generation));
      return saved.target;
    } catch (_) {
      return null;
    }
  }

  @override
  void onChange(Change<IndoorNavigationState> change) {
    super.onChange(change);
    final owner = _checkpointOwner;
    final store = checkpoints;
    if (owner == null || store == null) return;
    final next = change.nextState;
    final before = change.currentState;
    final route = next.route;
    if (next.sessionId.isEmpty ||
        next.arrived ||
        (next.routeInvalid && !next.recalculating)) {
      if (before.route != null) _writeCheckpoint(store, owner, null);
    } else if (route != null &&
        !next.routeInvalid &&
        (route != before.route ||
            next.progress?.nodeIndex != before.progress?.nodeIndex ||
            before.routeInvalid)) {
      _writeCheckpoint(
        store,
        owner,
        NavigationCheckpoint(
          sessionId: next.sessionId,
          target: next.target!,
          route: route,
          reachedIndex: next.progress?.nodeIndex ?? 0,
        ),
      );
    }
  }

  void _writeCheckpoint(
    NavigationCheckpointStore store,
    String owner,
    NavigationCheckpoint? value,
  ) {
    final pending = _checkpointWrite;
    _checkpointWrite =
        (pending == null
                ? store.write(owner, value)
                : pending.then((_) => store.write(owner, value)))
            .catchError((Object _) {});
  }

  Future<void> start(NavigationTarget target) async {
    if (_starting) return;
    if (state.sessionId.isNotEmpty) {
      if (state.target?.siteId == target.siteId &&
          state.target?.nodeId == target.nodeId) {
        return;
      }
      await stop();
      if (isClosed || _starting) return;
    }
    _starting = true;
    final generation = ++_generation;
    final preferenceSource = guestPreferences;
    if (preferenceSource != null) {
      try {
        final preference = await preferenceSource();
        if (preference != null) {
          target = NavigationTarget(
            siteId: target.siteId,
            nodeId: target.nodeId,
            name: target.name,
            preferences: preference,
          );
        }
      } catch (_) {
        // A storage failure must leave the start and manual origin available.
      }
      if (generation != _generation || isClosed) {
        _starting = false;
        return;
      }
    }
    emit(
      IndoorNavigationState(
        sessionId: newUuid(),
        target: target,
        message: 'Buscando balizas de la sede…',
      ),
    );
    await _startScanner(target, generation);
  }

  Future<void> relocate() async {
    final target = state.target;
    if (target == null || _starting || state.arrived) return;
    _starting = true;
    _manualOriginUsedInAr = true;
    final generation = ++_generation;
    ++_routeRequest;
    _timer?.cancel();
    _timer = null;
    try {
      await _ble?.cancel();
      _ble = null;
      await scanner.stop();
      if (generation != _generation || isClosed) {
        _starting = false;
        return;
      }
      filter.clear();
      deviation.reset();
      _lastResolution = null;
      emit(
        state.copy(
          quality: LocationQuality.searching,
          mode: GuidanceMode.map,
          spatialReferenceReady: false,
          recalculating: false,
          message: 'Buscando una nueva referencia…',
        ),
      );
    } catch (error) {
      _starting = false;
      if (!isClosed && generation == _generation) _fail(error);
      return;
    }
    await _startScanner(target, generation);
  }

  Future<void> _startScanner(NavigationTarget target, int generation) async {
    try {
      _inventory = await repository.beacons(target.siteId);
      if (generation != _generation || isClosed) return;
      if (_inventory.isEmpty) {
        throw const NavigationFailure(
          'La sede no tiene balizas activas con identidad y referencia espacial.',
        );
      }
      _ble = scanner.events.listen(_onBle, onError: (Object e) => _fail(e));
      await scanner.start(_inventory);
      if (generation != _generation || isClosed) {
        await scanner.stop();
        return;
      }
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => tick());
    } catch (e) {
      if (generation == _generation && !isClosed) {
        await _ble?.cancel();
        _ble = null;
        _fail(e);
      }
    } finally {
      _starting = false;
    }
  }

  void _onBle(BleScanEvent event) {
    if (isClosed || state.arrived) return;
    if (event is BleObservationReceived) {
      if (filter.add(event.observation, clock(), _inventory)) {
        unawaited(resolve());
      }
    } else if (event is BleScanStatusChanged &&
        {
          'bluetoothOff',
          'permissionsDenied',
          'locationOff',
          'unsupported',
          'error',
        }.contains(event.status)) {
      if (_hasPendingManualOrigin || state.spatialReferenceReady) return;
      deviation.reset();
      emit(
        state.copy(
          quality: LocationQuality.error,
          message: event.message.isEmpty
              ? 'Revisa Bluetooth, permisos y ubicación.'
              : event.message,
          mode: GuidanceMode.map,
          spatialReferenceReady: false,
        ),
      );
    }
  }

  void tick() {
    if (isClosed || state.sessionId.isEmpty || state.arrived) return;
    final samples = filter.snapshot(clock());
    if (state.quality == LocationQuality.error && samples.isEmpty) return;
    final hasTrackedArReference =
        state.mode == GuidanceMode.ar && state.spatialReferenceReady;
    if (_hasPendingManualOrigin) return;
    if ((samples.length < 2 && state.mode != GuidanceMode.ar) ||
        (!hasTrackedArReference &&
            state.position != null &&
            clock().difference(state.position!.observedAt) > fixLifetime)) {
      deviation.reset();
      emit(
        state.copy(
          quality: state.position == null
              ? LocationQuality.searching
              : LocationQuality.signalLost,
          mode: state.mode == GuidanceMode.fallback
              ? GuidanceMode.fallback
              : GuidanceMode.map,
          spatialReferenceReady: false,
          message: 'Señal insuficiente. Acércate a una referencia reconocida.',
        ),
      );
    }
    unawaited(resolve());
  }

  Future<void> resolve() async {
    if (isClosed ||
        state.arrived ||
        _resolving ||
        _hasPendingManualOrigin ||
        state.target == null ||
        (_lastResolution != null &&
            clock().difference(_lastResolution!) <
                const Duration(seconds: 2))) {
      return;
    }
    final now = clock();
    final signals = filter
        .snapshot(now)
        .where(
          (beacon) =>
              beacon.filteredDeviation <= 6 &&
              now.difference(beacon.observedAt) <= const Duration(seconds: 2),
        )
        .toList();
    if (signals.length < 2) return;
    _resolving = true;
    _lastResolution = clock();
    final generation = _generation;
    try {
      final position = await repository.resolve(state.target!.siteId, signals);
      if (isClosed ||
          state.arrived ||
          generation != _generation ||
          _hasPendingManualOrigin) {
        return;
      }
      if (position == null) {
        deviation.reset();
        if (state.mode == GuidanceMode.ar &&
            (state.spatialReferenceReady ||
                (state.position != null &&
                    clock().difference(state.position!.observedAt) <=
                        fixLifetime))) {
          return;
        }
        _doorArrival.reset();
        emit(
          state.copy(
            quality: LocationQuality.lowConfidence,
            message:
                'La señal recibida no coincide con una referencia del plano. '
                'Ubícate en un punto de referencia y mantén el teléfono quieto unos segundos.',
            mode: GuidanceMode.map,
            spatialReferenceReady: false,
          ),
        );
      } else {
        await acceptPosition(position);
      }
    } catch (e) {
      if (!isClosed && generation == _generation) _fail(e);
    } finally {
      _resolving = false;
    }
  }

  bool get _hasPendingManualOrigin {
    final position = state.position;
    return position != null &&
        position.userConfirmed &&
        !_manualOriginUsedInAr &&
        clock().difference(position.observedAt) < manualOriginLifetime;
  }

  Future<void> confirmMapOrigin(
    IndoorSiteMap map,
    FloorMap floor,
    MapPoint point,
  ) async {
    final target = state.target;
    if (isClosed ||
        state.arrived ||
        target == null ||
        target.siteId != map.siteId ||
        target.nodeId == point.id ||
        !identical(map.floor(floor.floorId, floor.planVersionId), floor) ||
        !floor.points.contains(point) ||
        !map.links.any(
          (link) =>
              link.sourceNodeId == point.id ||
              (link.bidirectional && link.targetNodeId == point.id),
        )) {
      return;
    }

    ++_routeRequest;
    _manualOriginUsedInAr = false;
    deviation.reset();
    final position = IndoorPosition(
      siteId: map.siteId,
      floorId: floor.floorId,
      nodeId: point.id,
      modelVersionId: map.modelVersionId,
      planVersionId: floor.planVersionId,
      x: point.x,
      y: point.y,
      observedAt: clock(),
      reliable: true,
      metersPerUnit: floor.metersPerUnit,
      userConfirmed: true,
    );
    final savedRoute = state.route;
    if (savedRoute != null && !state.routeInvalid && state.position == null) {
      final progress = _tracker.match(
        savedRoute,
        position,
        previous: state.progress,
      );
      if (progress != null &&
          progress.nodeIndex >= (state.progress?.nodeIndex ?? 0)) {
        emit(
          state.copy(
            position: position,
            quality: LocationQuality.located,
            progress: progress,
            message: 'Ubicación confirmada. Continúa tu recorrido.',
          ),
        );
        return;
      }
    }
    emit(
      IndoorNavigationState(
        sessionId: state.sessionId,
        target: target,
        quality: LocationQuality.located,
        route: savedRoute,
        progress: state.progress,
        routeInvalid: savedRoute != null,
        position: position,
        message: 'Ubicación confirmada en el plano.',
      ),
    );
    await recalculate(retry: true);
  }

  Future<void> acceptPosition(IndoorPosition position) async {
    final target = state.target;
    if (isClosed ||
        state.arrived ||
        target == null ||
        position.siteId != target.siteId ||
        position.observedAt.isAfter(clock().add(const Duration(seconds: 2))) ||
        clock().difference(position.observedAt) > fixLifetime ||
        (state.position != null &&
            !position.observedAt.isAfter(state.position!.observedAt))) {
      return;
    }
    if (!position.reliable) {
      deviation.reset();
      _doorArrival.reset();
      emit(
        state.copy(
          quality: LocationQuality.lowConfidence,
          mode: GuidanceMode.map,
          spatialReferenceReady: false,
          message:
              'Ubicación no confiable. Detente y vuelve a buscar una referencia.',
        ),
      );
      return;
    }
    final isResumeFix = state.position == null && state.route != null;
    emit(
      state.copy(
        position: position,
        quality: LocationQuality.located,
        message: 'Ubicación detectada.',
      ),
    );
    if (state.route == null) {
      await recalculate();
      return;
    }
    final route = state.route!;
    if (route.modelVersionId != position.modelVersionId) {
      emit(
        state.copy(
          routeInvalid: true,
          spatialReferenceReady: false,
          message: 'El mapa cambió. Actualizando recorrido…',
        ),
      );
      await recalculate();
      return;
    }
    // AR progress is based on tracked waypoints. A snapped BLE observation
    // can identify a reference even before the visitor has reached it.
    final progress = _tracker.match(route, position, previous: state.progress);
    if (isResumeFix &&
        (progress == null ||
            progress.nodeIndex < (state.progress?.nodeIndex ?? 0))) {
      await recalculate(retry: true);
      return;
    }
    if (route.legKinds.isNotEmpty && route.legKinds.last == 'DOORWAY') {
      _doorArrival.watch(route);
      if (state.mode != GuidanceMode.ar &&
          (state.progress?.nodeIndex ?? 0) == route.nodes.length - 2 &&
          _doorArrival.onBle(position, now: clock()).arrived) {
        _arrive(route.nodes.length - 1);
        return;
      }
    }
    if (state.mode != GuidanceMode.ar &&
        progress != null &&
        !(progress.fraction == 1 &&
            route.legKinds.isNotEmpty &&
            route.legKinds.last == 'DOORWAY') &&
        progress.nodeIndex >= (state.progress?.nodeIndex ?? 0)) {
      emit(
        state.copy(
          progress: progress,
          message: progress.fraction == 1
              ? 'Has llegado a tu destino.'
              : progress.floorChanged
              ? 'Cambio de piso confirmado.'
              : 'Continúa por la ruta indicada.',
        ),
      );
    }
    if (progress == null && route.nodes.any((n) => n.id == position.nodeId)) {
      deviation.reset();
      emit(
        state.copy(
          quality: LocationQuality.lowConfidence,
          message: 'Confirma la referencia del piso antes de continuar.',
          mode: GuidanceMode.map,
          spatialReferenceReady: false,
        ),
      );
      return;
    }
    if (deviation.update(route, position)) {
      if (state.recalculating) return;
      emit(
        state.copy(
          routeInvalid: true,
          message: 'Desvío confirmado. Recalculando tu ruta…',
        ),
      );
      await recalculate();
    }
  }

  void arOpened() {
    if (!canOpenAr) return;
    emit(
      state.copy(
        mode: GuidanceMode.ar,
        spatialReferenceReady: false,
        fallbackReason: '',
      ),
    );
  }

  bool get canOpenAr =>
      state.canGuide &&
      state.progress?.fraction != 1 &&
      (state.position?.userConfirmed != true || _hasPendingManualOrigin) &&
      (state.position?.metersPerUnit ?? 0) > 0 &&
      state.position!.metersPerUnit!.isFinite &&
      (state.position!.userConfirmed ||
          clock().difference(state.position!.observedAt) <= fixLifetime);

  void arCalibrated() {
    if (state.mode == GuidanceMode.ar) {
      _manualOriginUsedInAr = true;
      emit(state.copy(spatialReferenceReady: true));
    }
  }

  void arCalibrationLost() {
    if (state.mode == GuidanceMode.ar) {
      emit(state.copy(spatialReferenceReady: false));
    }
  }

  void returnToMap(String message, {bool fallback = false}) {
    if (state.sessionId.isEmpty) return;
    if (state.mode == GuidanceMode.ar) _manualOriginUsedInAr = true;
    emit(
      state.copy(
        mode: fallback && !state.arrived
            ? GuidanceMode.fallback
            : GuidanceMode.map,
        spatialReferenceReady: false,
        message: state.arrived ? 'Llegaste a ${state.target!.name}.' : message,
        fallbackReason: fallback && !state.arrived ? message : '',
      ),
    );
  }

  bool acceptArProgress(String nodeId, {required bool arrived}) {
    final route = state.route;
    final position = state.position;
    if (state.arrived ||
        state.mode != GuidanceMode.ar ||
        !state.spatialReferenceReady ||
        route == null ||
        position == null) {
      return false;
    }
    final index = route.nodes.indexWhere(
      (node) =>
          node.id == nodeId &&
          node.floorId == position.floorId &&
          node.planVersionId == position.planVersionId,
    );
    if (index < 0) return false;
    final reached = arrived ? index : index - 1;
    final previous = state.progress?.nodeIndex ?? 0;
    if (reached != previous + 1) return false;
    final count = route.nodes.length;
    if (arrived && index == count - 1) {
      _arrive(index);
    } else if (reached >= 0 && reached < count - 1) {
      emit(
        state.copy(
          progress: RouteProgress(
            reached,
            reached,
            reached / (count - 1),
            false,
          ),
        ),
      );
    }
    return true;
  }

  void confirmArrival() {
    if (state.canConfirmArrival) _arrive(state.route!.nodes.length - 1);
  }

  void _arrive(int nodeIndex) {
    emit(
      state.copy(
        progress: RouteProgress(nodeIndex, nodeIndex - 1, 1, false),
        message: 'Llegaste a ${state.target!.name}.',
      ),
    );
  }

  Future<void> recalculate({bool retry = false}) async {
    if (state.arrived ||
        state.target == null ||
        state.position == null ||
        state.quality != LocationQuality.located ||
        state.recalculating) {
      return;
    }
    if (!retry &&
        _lastRouteRequest != null &&
        clock().difference(_lastRouteRequest!) < cooldown) {
      return;
    }
    final request = ++_routeRequest, generation = _generation;
    final origin = state.position!, target = state.target!;
    _lastRouteRequest = clock();
    emit(
      state.copy(
        recalculating: true,
        routeInvalid: true,
        message: 'Calculando una ruta compatible…',
        mode: GuidanceMode.map,
        spatialReferenceReady: false,
      ),
    );
    try {
      final route = await repository.route(target, origin);
      if (isClosed || request != _routeRequest || generation != _generation) {
        return;
      }
      if (state.position?.nodeId != origin.nodeId ||
          state.position?.floorId != origin.floorId ||
          state.position?.planVersionId != origin.planVersionId ||
          route.modelVersionId != state.position?.modelVersionId) {
        emit(
          state.copy(
            recalculating: false,
            routeInvalid: true,
            message: 'El origen cambió. Reintenta con tu ubicación actual.',
          ),
        );
        return;
      }
      if (route.siteId != target.siteId ||
          route.nodes.last.id != target.nodeId) {
        throw const NavigationFailure('La ruta no corresponde al destino.');
      }
      final progress = _tracker.match(route, origin);
      if (progress == null) {
        throw const NavigationFailure(
          'La ruta no corresponde al plano de origen.',
        );
      }
      deviation.reset();
      emit(
        state.copy(
          route: route,
          progress: progress,
          routeInvalid: false,
          recalculating: false,
          message: 'Ruta actualizada. Puedes continuar.',
        ),
      );
    } catch (e) {
      if (!isClosed && generation == _generation && request == _routeRequest) {
        emit(
          state.copy(recalculating: false, routeInvalid: true, message: '$e'),
        );
      }
    }
  }

  bool tracking(Map<Object?, Object?> event) {
    if (isClosed || state.arrived || state.sessionId.isEmpty) return false;
    if (!{
      'normal',
      'recovered',
      'lost',
      'limited',
      'unsupported',
      'permission_denied',
      'closed',
      'error',
    }.contains(event['state'])) {
      return false;
    }
    final time = DateTime.tryParse('${event['timestampUtc']}');
    if (time == null ||
        time.isAfter(clock().add(const Duration(seconds: 2))) ||
        clock().difference(time) > const Duration(seconds: 15) ||
        (_lastArEvent != null && !time.isAfter(_lastArEvent!))) {
      return false;
    }
    _lastArEvent = time;
    final tracking = '${event['state']}';
    if ({
      'lost',
      'limited',
      'unsupported',
      'permission_denied',
      'closed',
      'error',
    }.contains(tracking)) {
      emit(
        state.copy(
          mode: GuidanceMode.fallback,
          spatialReferenceReady: false,
          message: tracking == 'closed'
              ? 'Continúas en el mapa 2D.'
              : 'Referencia AR perdida. Continúa en el mapa 2D.',
        ),
      );
    } else if ({'normal', 'recovered'}.contains(tracking)) {
      // Tracking alone does not align the AR frame with published plan coordinates.
      emit(
        state.copy(
          message:
              'Tracking recuperado. Recalibra la referencia espacial antes de volver a AR.',
        ),
      );
    }
    return true;
  }

  void _fail(Object error) {
    if (!isClosed && !state.arrived) {
      emit(
        state.copy(
          quality: LocationQuality.error,
          mode: GuidanceMode.map,
          spatialReferenceReady: false,
          message: '$error',
        ),
      );
    }
  }

  Future<void> stop() async {
    ++_generation;
    ++_routeRequest;
    _timer?.cancel();
    _timer = null;
    await _ble?.cancel();
    _ble = null;
    await scanner.stop();
    filter.clear();
    deviation.reset();
    _lastResolution = null;
    _lastRouteRequest = null;
    _lastArEvent = null;
    _doorArrival.reset();
    _manualOriginUsedInAr = false;
    if (!isClosed) emit(const IndoorNavigationState());
    final pending = _checkpointWrite;
    if (pending != null) await pending;
  }

  @override
  Future<void> close() async {
    _checkpointOwner = null;
    await stop();
    return super.close();
  }
}
