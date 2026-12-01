import 'dart:math' as math;

import '../entities/indoor_navigation.dart';

/// From the least to the most urgent: a more urgent instruction interrupts.
enum VoicePriority { info, turn, floorChange, reroute, arrival }

class VoiceInstruction {
  const VoiceInstruction(this.text, this.priority);
  final String text;
  final VoicePriority priority;

  @override
  bool operator ==(Object other) =>
      other is VoiceInstruction &&
      other.text == text &&
      other.priority == priority;

  @override
  int get hashCode => Object.hash(text, priority);

  @override
  String toString() => '$priority: $text';
}

enum RouteTurn { straight, left, right, around }

/// Name of a published floor, or `null` if it is not known.
typedef FloorNames = String? Function(String floorId, String planVersionId);

/// Turns the steps of a route into sentences for the visitor (PR-325). It
/// only says what the published route supports.
class VoiceInstructionService {
  const VoiceInstructionService();

  /// Same thresholds as the AR guide, so both say the same.
  static const turnDegrees = 28.0, aroundDegrees = 145.0;

  VoiceInstruction start(
    PublishedRoute route,
    int nodeIndex,
    String destination,
    FloorNames floorName,
  ) => _join(
    'Comienza tu recorrido hacia $destination.',
    VoicePriority.turn,
    atNode(route, nodeIndex, floorName),
  );

  VoiceInstruction rerouted(
    PublishedRoute route,
    int nodeIndex,
    FloorNames floorName,
  ) => _join(
    'Ruta actualizada.',
    VoicePriority.reroute,
    atNode(route, nodeIndex, floorName),
  );

  VoiceInstruction arrived(String destination) =>
      VoiceInstruction('Llegaste a $destination.', VoicePriority.arrival);

  /// What to do at a node, or `null` if it is to go on. [turns] is false when
  /// the AR guide says them, because it knows where the visitor looks at.
  VoiceInstruction? atNode(
    PublishedRoute route,
    int index,
    FloorNames floorName, {
    bool turns = true,
  }) {
    final nodes = route.nodes;
    if (index < 0 || index >= nodes.length - 1) return null;
    final node = nodes[index], next = nodes[index + 1];
    final kind = index < route.legKinds.length ? route.legKinds[index] : null;
    final entered = index > 0 && !_sameFloor(nodes[index - 1], node);
    final arrival = entered
        ? 'Llegaste ${_to(floorName(node.floorId, node.planVersionId), 'al piso indicado', 'a')}.'
        : null;
    if (!_sameFloor(node, next)) {
      final floor = _to(
        floorName(next.floorId, next.planVersionId),
        'hacia el siguiente piso',
        'hacia',
      );
      final how = switch (kind) {
        'ELEVATOR' => 'Toma el ascensor',
        'STAIRS' => 'Toma las escaleras',
        'RAMP' => 'Toma la rampa',
        _ => 'Cambia de piso',
      };
      return VoiceInstruction(
        [?arrival, '$how $floor.'].join(' '),
        VoicePriority.floorChange,
      );
    }
    if (arrival != null) {
      return VoiceInstruction(
        '$arrival Continúa por la ruta indicada.',
        VoicePriority.floorChange,
      );
    }
    final turn = turns ? turnAt(route, index) : RouteTurn.straight;
    final door = kind == 'DOORWAY';
    final last = index == nodes.length - 2;
    final action = switch (turn) {
      RouteTurn.left => 'Gira a la izquierda',
      RouteTurn.right => 'Gira a la derecha',
      RouteTurn.around => 'Da media vuelta',
      RouteTurn.straight => null,
    };
    if (action == null && !door && !(last && index > 0 && turns)) return null;
    final sentence = action == null
        ? (door ? 'Pasa por la puerta' : 'Continúa recto')
        : (door ? '$action y pasa por la puerta' : action);
    return VoiceInstruction(
      last ? '$sentence. Tu destino está cerca.' : '$sentence.',
      VoicePriority.turn,
    );
  }

  /// Turn between the leg that reaches a node and the one that leaves it.
  /// Legs without length are skipped, because they have no direction.
  RouteTurn turnAt(PublishedRoute route, int index) {
    final nodes = route.nodes;
    if (index <= 0 || index >= nodes.length - 1) return RouteTurn.straight;
    final node = nodes[index];
    RouteNode? before, after;
    for (var i = index - 1; i >= 0 && _sameFloor(nodes[i], node); i--) {
      if (!_samePoint(nodes[i], node)) {
        before = nodes[i];
        break;
      }
    }
    for (
      var i = index + 1;
      i < nodes.length && _sameFloor(nodes[i], node);
      i++
    ) {
      if (!_samePoint(nodes[i], node)) {
        after = nodes[i];
        break;
      }
    }
    if (before == null || after == null) return RouteTurn.straight;
    final ax = node.x - before.x, ay = node.y - before.y;
    final bx = after.x - node.x, by = after.y - node.y;
    // The y axis of the plan grows downwards: a positive angle is clockwise.
    final degrees =
        math.atan2(ax * by - ay * bx, ax * bx + ay * by) * 180 / math.pi;
    if (degrees.abs() >= aroundDegrees) return RouteTurn.around;
    if (degrees >= turnDegrees) return RouteTurn.right;
    if (degrees <= -turnDegrees) return RouteTurn.left;
    return RouteTurn.straight;
  }

  static VoiceInstruction _join(
    String text,
    VoicePriority priority,
    VoiceInstruction? next,
  ) => next == null
      ? VoiceInstruction(text, priority)
      : VoiceInstruction(
          '$text ${next.text}',
          next.priority.index > priority.index ? next.priority : priority,
        );

  static bool _sameFloor(RouteNode a, RouteNode b) =>
      a.floorId == b.floorId && a.planVersionId == b.planVersionId;

  static bool _samePoint(RouteNode a, RouteNode b) =>
      (a.x - b.x).abs() < 1e-9 && (a.y - b.y).abs() < 1e-9;

  static String _to(String? name, String unknown, String preposition) {
    final text = name?.trim() ?? '';
    if (text.isEmpty) return unknown;
    return '$preposition ${int.tryParse(text) == null ? text : 'piso $text'}';
  }
}
