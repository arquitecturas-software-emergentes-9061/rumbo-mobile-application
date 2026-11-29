/// A straight piece of geometry in the coordinate frame of one floor plan.
class MapSegment {
  const MapSegment(this.x1, this.y1, this.x2, this.y2);
  final double x1, y1, x2, y2;

  @override
  bool operator ==(Object other) =>
      other is MapSegment &&
      other.x1 == x1 &&
      other.y1 == y1 &&
      other.x2 == x2 &&
      other.y2 == y2;

  @override
  int get hashCode => Object.hash(x1, y1, x2, y2);

  @override
  String toString() => 'MapSegment($x1, $y1 → $x2, $y2)';
}

/// A wall of the approved geometry and the openings (doors) cut into it,
/// expressed as fractions of the wall length between 0 and 1.
class MapWall {
  const MapWall(this.id, this.segment, {this.openings = const []});
  final String id;
  final MapSegment segment;
  final List<(double from, double to)> openings;
}

class MapPoint {
  const MapPoint({
    required this.id,
    required this.x,
    required this.y,
    required this.type,
    this.label,
  });
  final String id, type;
  final double x, y;
  final String? label;
}

/// One floor plan of the published model, ready to be drawn.
class FloorMap {
  FloorMap({
    required this.floorId,
    required this.planVersionId,
    required this.name,
    required this.width,
    required this.height,
    required this.metersPerUnit,
    List<MapWall> walls = const [],
    List<MapPoint> points = const [],
  }) : walls = List.unmodifiable(walls),
       points = List.unmodifiable(points);
  final String floorId, planVersionId, name;
  final double width, height, metersPerUnit;
  final List<MapWall> walls;
  final List<MapPoint> points;
}

/// A connection of the published graph, as approved by the clinic.
class MapLink {
  const MapLink({
    required this.id,
    required this.sourceNodeId,
    required this.targetNodeId,
    required this.type,
    required this.bidirectional,
  });
  final String id, sourceNodeId, targetNodeId, type;
  final bool bidirectional;

  bool joins(String from, String to) =>
      (sourceNodeId == from && targetNodeId == to) ||
      (bidirectional && sourceNodeId == to && targetNodeId == from);
}

/// The approved model of a site that the 2D map draws and checks routes against.
class IndoorSiteMap {
  IndoorSiteMap({
    required this.siteId,
    required this.modelVersionId,
    required List<FloorMap> floors,
    List<MapLink> links = const [],
  }) : floors = List.unmodifiable(floors),
       links = List.unmodifiable(links);
  final String siteId, modelVersionId;
  final List<FloorMap> floors;
  final List<MapLink> links;

  FloorMap? floor(String floorId, String planVersionId) {
    for (final floor in floors) {
      if (floor.floorId == floorId && floor.planVersionId == planVersionId) {
        return floor;
      }
    }
    return null;
  }

  MapLink? link(String? id, String from, String to) {
    for (final link in links) {
      if (id != null && link.id == id) {
        return link.joins(from, to) ? link : null;
      }
    }
    for (final link in links) {
      if (link.joins(from, to)) return link;
    }
    return null;
  }
}
