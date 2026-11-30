enum LocationQuality { searching, located, lowConfidence, signalLost, error }

enum GuidanceMode { map, ar, fallback }

class IndoorPosition {
  const IndoorPosition({
    required this.siteId,
    required this.floorId,
    required this.nodeId,
    required this.modelVersionId,
    required this.planVersionId,
    required this.x,
    required this.y,
    required this.observedAt,
    required this.reliable,
    this.metersPerUnit,
    this.userConfirmed = false,
  });
  final String siteId, floorId, nodeId, modelVersionId, planVersionId;
  final double x, y;
  final DateTime observedAt;
  final bool reliable;
  final bool userConfirmed;
  final double? metersPerUnit;
}

class RouteNode {
  const RouteNode(this.id, this.floorId, this.planVersionId, this.x, this.y);
  final String id, floorId, planVersionId;
  final double x, y;
}

class MobilityPreferences {
  const MobilityPreferences({
    this.accessibleOnly = false,
    this.avoidStairs = false,
    this.prioritizeElevators = false,
  });
  final bool accessibleOnly, avoidStairs, prioritizeElevators;
  Map<String, String> get query => {
    'accessibleOnly': '$accessibleOnly',
    'avoidStairs': '$avoidStairs',
    'prioritizeElevators': '$prioritizeElevators',
  };
}

class PublishedRoute {
  PublishedRoute({
    required this.siteId,
    required this.modelVersionId,
    required List<RouteNode> nodes,
    List<double?> legMeters = const [],
    List<String?> linkIds = const [],
    List<String?> legKinds = const [],
  }) : nodes = List.unmodifiable(nodes),
       legMeters = List.unmodifiable(legMeters),
       linkIds = List.unmodifiable(linkIds),
       legKinds = List.unmodifiable(legKinds) {
    if (nodes.isEmpty) throw const FormatException('Ruta sin nodos.');
  }
  final String siteId, modelVersionId;
  final List<RouteNode> nodes;
  final List<double?> legMeters;

  /// Published connection used by each leg, in route order, when the API reports it.
  final List<String?> linkIds;

  /// Connection type of each leg (CORRIDOR, DOORWAY, STAIRS, RAMP, ELEVATOR).
  final List<String?> legKinds;

  double? remainingMeters(int nodeIndex) {
    if (legMeters.length != nodes.length - 1 ||
        nodeIndex < 0 ||
        nodeIndex >= nodes.length) {
      return null;
    }
    var distance = 0.0;
    for (final meters in legMeters.skip(nodeIndex)) {
      if (meters == null || !meters.isFinite || meters < 0) return null;
      distance += meters;
    }
    return distance;
  }
}

class NavigationTarget {
  const NavigationTarget({
    required this.siteId,
    required this.nodeId,
    required this.name,
    this.preferences = const MobilityPreferences(),
  });
  final String siteId, nodeId, name;
  final MobilityPreferences preferences;
}

class NavigationFailure implements Exception {
  const NavigationFailure(this.message, {this.code = 'ERROR'});
  final String message, code;
  @override
  String toString() => message;
}
