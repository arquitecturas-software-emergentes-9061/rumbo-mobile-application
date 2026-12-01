import 'dart:async';

import 'package:flutter/services.dart';

import '../../application/indoor_navigation_cubit.dart';
import '../../domain/entities/indoor_navigation.dart';
import '../../domain/services/voice_instruction_service.dart';
import 'ar_platform_bridge.dart';

/// Synchronizes one Android AR presentation with the persistent Flutter session.
class NavigationArCoordinator {
  static const _alignInstruction =
      'Apunta hacia el primer tramo de la ruta y toca Alinear guía.';

  NavigationArCoordinator(
    this.navigation,
    this.bridge, {
    this.onTurn,
    this.onTrackingPaused,
  }) {
    _events = bridge.events.listen(
      (event) => unawaited(_onEvent(event)),
      onError: (Object _) {
        if (active) {
          unawaited(_fallback('Se perdió la conexión con la cámara.'));
        }
      },
    );
    _states = navigation.stream.listen((state) => unawaited(_onState(state)));
  }

  final IndoorNavigationCubit navigation;
  final ArPlatformBridge bridge;

  /// Receives the turn the AR guide shows, for the voice.
  final void Function(RouteTurn turn)? onTurn;
  final void Function()? onTrackingPaused;
  late final StreamSubscription<Map<Object?, Object?>> _events;
  late final StreamSubscription<IndoorNavigationState> _states;
  Timer? _deadline;
  bool active = false, _ready = false, _normal = false, _everTracked = false;
  bool _canAlignHeading = false;
  bool _manualFixSent = false;
  int _generation = 0;
  String? _arSession;
  PublishedRoute? _route;
  List<RouteNode> _nodes = [];
  Map<String, Object> _context = {};
  DateTime? _sentFix;
  String? _sentFixNode;
  int? _progressSent;
  String _status = 'Preparando cámara…';

  Future<void> open() async {
    if (active || !bridge.isSupportedPlatform || !navigation.canOpenAr) return;
    final state = navigation.state;
    final position = state.position!;
    final route = state.route!;
    final start = state.progress?.nodeIndex ?? 0;
    final origin = route.nodes[start];
    if (origin.floorId != position.floorId ||
        origin.planVersionId != position.planVersionId) {
      return;
    }
    final nodes = route.nodes
        .skip(start)
        .takeWhile(
          (node) =>
              node.floorId == origin.floorId &&
              node.planVersionId == origin.planVersionId,
        )
        .toList();
    if (nodes.length < 2) {
      navigation.returnToMap('Completa el cambio de piso en el mapa 2D.');
      return;
    }
    final generation = ++_generation;
    _arSession = '${state.sessionId}-ar-$generation';
    _context = {
      'protocolVersion': 1,
      'sessionId': _arSession!,
      'siteId': route.siteId,
      'floorId': origin.floorId,
      'mapVersion': route.modelVersionId,
    };
    _route = route;
    _nodes = nodes;
    _ready = _normal = _everTracked = false;
    _canAlignHeading = false;
    _manualFixSent = false;
    _sentFix = null;
    _sentFixNode = null;
    _progressSent = 0;
    _status = 'Preparando cámara…';
    active = true;
    navigation.arOpened();
    try {
      await bridge.openNavigation(state.target?.name ?? 'Tu destino');
      if (_generation != generation) return;
      if (!active) {
        await bridge.suspend();
      } else if (!_everTracked) {
        _scheduleFallback(
          const Duration(seconds: 18),
          'La cámara no pudo iniciar el tracking. Continúa en 2D.',
        );
      }
    } catch (error) {
      if (active && _generation == generation) {
        final message =
            error is PlatformException &&
                error.code == 'CAMERA_PERMISSION_REQUIRED'
            ? error.message
            : null;
        await _fallback(
          message ?? 'La guía AR no está disponible en este dispositivo.',
          suspend: false,
        );
      }
    }
  }

  Future<void> _onEvent(Map<Object?, Object?> event) async {
    if (!active) return;
    final state = event['state'];
    final reason = event['reason']?.toString() ?? '';
    final parts = <String, String>{};
    for (final part in reason.split(';')) {
      final i = part.indexOf('=');
      if (i > 0) parts[part.substring(0, i)] = part.substring(i + 1);
    }
    if (parts.containsKey('sessionId') && parts['sessionId'] != _arSession) {
      return;
    }
    try {
      switch (state) {
        case 'navigation_ready' when reason == 'android_host':
          if (_ready) return;
          await bridge.send('ReceiveRoute', {
            ..._context,
            'routeId': _arSession!,
            'revision': 1,
            'originNodeId': _nodes.first.id,
            'destinationNodeId': _nodes.last.id,
            'activeNodeId': _nodes[1].id,
            'nodes': [
              for (final node in _nodes)
                {
                  'nodeId': node.id,
                  'floorId': node.floorId,
                  'position': [node.x, -node.y, 0],
                },
            ],
          });
        case 'route_accepted':
          _ready = true;
          await _sendFix(navigation.state);
        case 'normal':
          if (_everTracked &&
              _manualFixSent &&
              !navigation.state.spatialReferenceReady) {
            await _fallback(
              'Se perdió la referencia. Confirma tu ubicación en el plano antes de volver a AR.',
            );
            return;
          }
          _normal = _everTracked = true;
          if (navigation.state.spatialReferenceReady) {
            _deadline?.cancel();
            await _setStatus('Tracking recuperado.');
          } else {
            _scheduleFallback(
              const Duration(seconds: 50),
              'No hay una referencia AR confiable. Continúa en 2D.',
            );
            await _setStatus(
              _canAlignHeading
                  ? _alignInstruction
                  : 'Preparando la orientación de la cámara…',
            );
          }
          await _sendFix(navigation.state);
        case 'lost':
        case 'limited':
          _normal = false;
          onTrackingPaused?.call();
          _canAlignHeading = false;
          if (_everTracked) {
            _scheduleFallback(
              const Duration(seconds: 2),
              'Se perdió el seguimiento de la cámara. Continúa en 2D.',
            );
          }
          await _setStatus('Recuperando el tracking…');
        case 'unsupported':
        case 'permission_denied':
          await _fallback('No se pudo activar la cámara. Continúa en 2D.');
        case 'closed':
        case 'show_map':
          await _fallback('Continúa tu recorrido en 2D.', suspend: false);
        case 'end_navigation':
          await _fallback('Recorrido finalizado.', suspend: false);
          await navigation.stop();
        case 'heading_alignment_ready':
          if (!_normal || !_ready) return;
          _canAlignHeading = true;
          await _setStatus(_alignInstruction);
        case 'heading_alignment_unavailable':
          _canAlignHeading = false;
          await _setStatus('Esperando una ubicación confiable en la ruta.');
        case 'calibration_walk':
          if (!_canAlignHeading) {
            await _setStatus('Esperando que se confirme tu posición.');
          }
        case 'align_heading':
          if (_normal && _canAlignHeading) {
            await bridge.send('ConfirmHeading', '');
          }
        case 'calibration_accepted':
          if (!_normal || !_ready || parts['sessionId'] != _arSession) return;
          _canAlignHeading = false;
          navigation.arCalibrated();
          _deadline?.cancel();
          await _setStatus('Guía AR activa');
        case 'calibration_required':
          _canAlignHeading = false;
          onTrackingPaused?.call();
          navigation.arCalibrationLost();
          _sentFix = null;
          _sentFixNode = null;
          await _setStatus('Buscando una referencia para recalibrar…');
          _scheduleFallback(
            const Duration(seconds: 45),
            'No se pudo recalibrar. Continúa en 2D.',
          );
        case 'recalibrate':
          await bridge.send('InvalidateCalibration', 'user_requested');
        case 'segment_changed':
        case 'arrived':
          final node = parts['activeNodeId'];
          final observedAt = DateTime.tryParse('${event['timestampUtc']}');
          if (!_ready ||
              !_normal ||
              node == null ||
              parts['sessionId'] != _arSession ||
              observedAt == null ||
              observedAt.isAfter(navigation.clock()) ||
              navigation.clock().difference(observedAt) >
                  const Duration(seconds: 2)) {
            return;
          }
          final finished = state == 'arrived';
          final accepted = navigation.acceptArProgress(node, arrived: finished);
          if (accepted && finished && !navigation.state.arrived) {
            await _fallback('Completa el cambio de piso en 2D.');
          }
        case 'guidance':
          if (!_normal || !navigation.state.spatialReferenceReady) return;
          final turn =
              RouteTurn.values.asNameMap()[parts['turn']] ?? RouteTurn.straight;
          onTurn?.call(turn);
          final text = switch (turn) {
            RouteTurn.left => 'Gira a la izquierda',
            RouteTurn.right => 'Gira a la derecha',
            RouteTurn.around => 'Da media vuelta',
            RouteTurn.straight => 'Avanza recto',
          };
          final meters = int.tryParse(parts['meters'] ?? '');
          final instruction = meters == null ? text : '$text · $meters m';
          if (instruction != _status) await _setStatus(instruction);
        case 'navigation_error' when !_ready:
          await _fallback('La ruta no pudo cargarse en AR. Continúa en 2D.');
        case 'navigation_error' when parts['message'] == 'heading':
          final message = switch (parts['code']) {
            'floor_required' =>
              'Mueve el teléfono lentamente para que la cámara detecte el piso.',
            'camera_too_vertical' =>
              'Levanta un poco el teléfono y apunta hacia el primer tramo.',
            'tracking_required' => 'Espera a que la cámara siga tu entorno.',
            _ => 'Quédate en tu posición mientras se actualiza la ubicación.',
          };
          await _setStatus(message);
      }
    } catch (_) {
      if (active) {
        await _fallback('No se pudo sincronizar la guía AR. Continúa en 2D.');
      }
    }
  }

  Future<void> _onState(IndoorNavigationState state) async {
    if (!active || !identical(state, navigation.state)) return;
    final position = state.position;
    if (state.progress?.fraction == 1) {
      await _fallback('Has llegado a tu destino.');
      return;
    }
    if (state.mode != GuidanceMode.ar ||
        !identical(state.route, _route) ||
        position?.floorId != _context['floorId'] ||
        position?.planVersionId != _nodes.first.planVersionId) {
      final message =
          state.routeInvalid || state.quality != LocationQuality.located
          ? state.message
          : 'Continúa en el mapa 2D.';
      await _fallback(message);
      return;
    }
    try {
      await _sendFix(state);
      if (!active) return;
      final progress = state.progress;
      if (_ready &&
          _normal &&
          state.spatialReferenceReady &&
          progress != null) {
        final reached = state.route!.nodes[progress.nodeIndex].id;
        final index = _nodes.indexWhere((node) => node.id == reached);
        if (index > (_progressSent ?? 0) && index < _nodes.length - 1) {
          _progressSent = index;
          await bridge.send('ReceiveProgress', {
            ..._context,
            'routeId': _arSession!,
            'revision': 1,
            'activeNodeId': _nodes[index + 1].id,
            'state': 'navigating',
            'capturedAtUnixMs': DateTime.now().millisecondsSinceEpoch,
            'confidence': [.8],
          });
        }
      }
      await bridge.updateHud(
        _status,
        ((progress?.fraction ?? 0) * 100).round(),
      );
    } catch (_) {
      if (active) {
        await _fallback('No se pudo sincronizar la guía AR. Continúa en 2D.');
      }
    }
  }

  Future<void> _sendFix(IndoorNavigationState state) async {
    final pos = state.position;
    final scale = pos?.metersPerUnit;
    if (!active ||
        !_ready ||
        !_normal ||
        pos == null ||
        !pos.reliable ||
        scale == null ||
        !scale.isFinite ||
        scale <= 0 ||
        pos.observedAt == _sentFix) {
      return;
    }
    final maxAge = pos.userConfirmed
        ? IndoorNavigationCubit.manualOriginLifetime
        : const Duration(seconds: 2);
    if (navigation.clock().difference(pos.observedAt) >= maxAge ||
        (pos.userConfirmed &&
            (_manualFixSent || state.spatialReferenceReady))) {
      return;
    }
    if (state.spatialReferenceReady) {
      // The API returns a snapped map node. Reusing it while the camera moves
      // would pull the AR frame along with the visitor on the same segment.
      final reached = state.route!.nodes[state.progress!.nodeIndex];
      if (pos.nodeId == _sentFixNode || pos.nodeId != reached.id) return;
    }
    if (pos.userConfirmed) _manualFixSent = true;
    _sentFix = pos.observedAt;
    _sentFixNode = pos.nodeId;
    await bridge.send('ReceivePositionFix', {
      ..._context,
      'nodeId': pos.nodeId,
      'position': [pos.x, -pos.y, 0],
      'metersPerMapUnit': [scale],
      'capturedAtUnixMs': pos.observedAt.millisecondsSinceEpoch,
      if (pos.userConfirmed) 'userConfirmed': true,
    });
  }

  Future<void> _setStatus(String status) async {
    _status = status;
    await bridge.updateHud(
      status,
      ((navigation.state.progress?.fraction ?? 0) * 100).round(),
    );
  }

  void _scheduleFallback(Duration duration, String message) {
    _deadline?.cancel();
    _deadline = Timer(duration, () => unawaited(_fallback(message)));
  }

  Future<void> _fallback(String message, {bool suspend = true}) async {
    if (!active) return;
    active = false;
    _deadline?.cancel();
    navigation.returnToMap(message, fallback: true);
    if (suspend) {
      try {
        await bridge.suspend();
      } catch (_) {}
    }
  }

  void dispose() {
    if (active) unawaited(_fallback('Continúa tu recorrido en 2D.'));
    _deadline?.cancel();
    unawaited(_events.cancel());
    unawaited(_states.cancel());
  }
}
