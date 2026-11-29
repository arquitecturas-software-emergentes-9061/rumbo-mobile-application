import '../entities/indoor_navigation.dart';
import '../entities/indoor_site_map.dart';

enum LegRejection { modelVersion, unknownFloor, unknownLink, crossesWall }

/// A same-floor leg that passed every check and may be drawn as a line.
class DrawnLeg {
  const DrawnLeg({
    required this.index,
    required this.floorId,
    required this.planVersionId,
    required this.segment,
    this.kind,
  });
  final int index;
  final String floorId, planVersionId;
  final MapSegment segment;
  final String? kind;
}

/// A validated leg that leaves one floor for another (stairs, ramp or elevator).
class FloorChange {
  const FloorChange({
    required this.index,
    required this.from,
    required this.to,
    this.kind,
  });
  final int index;
  final RouteNode from, to;
  final String? kind;
}

/// What the 2D map may show of a route: only approved legs, never shortcuts.
class RouteDrawing {
  RouteDrawing({
    required List<DrawnLeg> legs,
    required List<FloorChange> changes,
    required Map<int, LegRejection> rejected,
    required List<(String floorId, String planVersionId)> floors,
  }) : legs = List.unmodifiable(legs),
       changes = List.unmodifiable(changes),
       rejected = Map.unmodifiable(rejected),
       floors = List.unmodifiable(floors);
  final List<DrawnLeg> legs;
  final List<FloorChange> changes;
  final Map<int, LegRejection> rejected;

  /// Floors the route visits, in the order it visits them.
  final List<(String floorId, String planVersionId)> floors;

  bool get complete => rejected.isEmpty;

  List<DrawnLeg> on(String floorId, String planVersionId) => legs
      .where(
        (leg) => leg.floorId == floorId && leg.planVersionId == planVersionId,
      )
      .toList();
}

/// Checks a route against the published geometry before it is drawn.
class RouteMapService {
  const RouteMapService();
  static const _epsilon = 1e-9;

  RouteDrawing plan(PublishedRoute route, IndoorSiteMap map) {
    final legs = <DrawnLeg>[];
    final changes = <FloorChange>[];
    final rejected = <int, LegRejection>{};
    final floors = <(String, String)>[];
    for (final node in route.nodes) {
      final key = (node.floorId, node.planVersionId);
      if (!floors.contains(key)) floors.add(key);
    }
    final solidByFloor = <FloorMap, List<MapSegment>>{};
    for (var i = 0; i < route.nodes.length - 1; i++) {
      final a = route.nodes[i], b = route.nodes[i + 1];
      if (route.modelVersionId != map.modelVersionId) {
        rejected[i] = LegRejection.modelVersion;
        continue;
      }
      final floorA = map.floor(a.floorId, a.planVersionId);
      final floorB = map.floor(b.floorId, b.planVersionId);
      if (floorA == null || floorB == null) {
        rejected[i] = LegRejection.unknownFloor;
        continue;
      }
      final linkId = i < route.linkIds.length ? route.linkIds[i] : null;
      final link = map.link(linkId, a.id, b.id);
      if (link == null) {
        rejected[i] = LegRejection.unknownLink;
        continue;
      }
      final kind = i < route.legKinds.length ? route.legKinds[i] : link.type;
      if (floorA != floorB) {
        changes.add(
          FloorChange(index: i, from: a, to: b, kind: kind ?? link.type),
        );
        continue;
      }
      final segment = MapSegment(a.x, a.y, b.x, b.y);
      final solid = solidByFloor.putIfAbsent(
        floorA,
        () => [for (final wall in floorA.walls) ...wallPieces(wall).solid],
      );
      if (solid.any((wall) => crosses(segment, wall))) {
        rejected[i] = LegRejection.crossesWall;
        continue;
      }
      legs.add(
        DrawnLeg(
          index: i,
          floorId: a.floorId,
          planVersionId: a.planVersionId,
          segment: segment,
          kind: kind ?? link.type,
        ),
      );
    }
    return RouteDrawing(
      legs: legs,
      changes: changes,
      rejected: rejected,
      floors: floors,
    );
  }

  /// Splits a wall into the solid parts and the openings cut by its doors.
  static ({List<MapSegment> solid, List<MapSegment> openings}) wallPieces(
    MapWall wall,
  ) {
    final w = wall.segment;
    final cuts =
        wall.openings
            .map((o) => (o.$1.clamp(0.0, 1.0), o.$2.clamp(0.0, 1.0)))
            .where((o) => o.$2 > o.$1)
            .toList()
          ..sort((p, q) => p.$1.compareTo(q.$1));
    MapSegment at(double from, double to) => MapSegment(
      w.x1 + (w.x2 - w.x1) * from,
      w.y1 + (w.y2 - w.y1) * from,
      w.x1 + (w.x2 - w.x1) * to,
      w.y1 + (w.y2 - w.y1) * to,
    );
    final solid = <MapSegment>[], openings = <MapSegment>[];
    var cursor = 0.0;
    for (final (from, to) in cuts) {
      if (from > cursor) solid.add(at(cursor, from));
      if (to > cursor) {
        openings.add(at(from < cursor ? cursor : from, to));
        cursor = to;
      }
    }
    if (cursor < 1) solid.add(at(cursor, 1));
    return (solid: solid, openings: openings);
  }

  /// True when the two segments cross each other's interior. Touching at an
  /// end or running along the same line is not a crossing.
  static bool crosses(MapSegment p, MapSegment q) {
    double side(
      double ax,
      double ay,
      double bx,
      double by,
      double cx,
      double cy,
    ) => (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
    final d1 = side(q.x1, q.y1, q.x2, q.y2, p.x1, p.y1);
    final d2 = side(q.x1, q.y1, q.x2, q.y2, p.x2, p.y2);
    final d3 = side(p.x1, p.y1, p.x2, p.y2, q.x1, q.y1);
    final d4 = side(p.x1, p.y1, p.x2, p.y2, q.x2, q.y2);
    return ((d1 > _epsilon && d2 < -_epsilon) ||
            (d1 < -_epsilon && d2 > _epsilon)) &&
        ((d3 > _epsilon && d4 < -_epsilon) ||
            (d3 < -_epsilon && d4 > _epsilon));
  }
}
