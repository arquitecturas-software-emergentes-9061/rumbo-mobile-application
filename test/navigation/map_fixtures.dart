import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_site_map.dart';

/// Two floors: a corridor on floor 1 split by a wall with a door, and an
/// elevator that reaches floor 2.
///
/// Floor 1 (100 × 60): wall at x = 50 from y = 0 to 60, door between 40%
/// and 60% of its length (y 24–36). Nodes: a (10,30) · door d (50,30) ·
/// b (80,30) · e elevator (90,50) · off (80,10).
IndoorSiteMap siteMap({String version = 'v1'}) => IndoorSiteMap(
  siteId: 'site',
  modelVersionId: version,
  floors: [
    FloorMap(
      floorId: 'f1',
      planVersionId: 'p1',
      name: 'Piso 1',
      width: 100,
      height: 60,
      metersPerUnit: 0.1,
      walls: const [
        MapWall('w1', MapSegment(50, 0, 50, 60), openings: [(0.4, 0.6)]),
        MapWall('w2', MapSegment(0, 0, 100, 0)),
      ],
      points: const [
        MapPoint(id: 'a', x: 10, y: 30, type: 'ACCESS'),
        MapPoint(id: 'd', x: 50, y: 30, type: 'INTERSECTION'),
        MapPoint(id: 'b', x: 80, y: 30, type: 'INTERSECTION'),
        MapPoint(id: 'e', x: 90, y: 50, type: 'VERTICAL_LINK'),
        MapPoint(id: 'off', x: 80, y: 10, type: 'DESTINATION', label: 'Caja'),
      ],
    ),
    FloorMap(
      floorId: 'f2',
      planVersionId: 'p2',
      name: 'Piso 2',
      width: 100,
      height: 60,
      metersPerUnit: 0.1,
      points: const [
        MapPoint(id: 'e2', x: 90, y: 50, type: 'VERTICAL_LINK'),
        MapPoint(
          id: 'goal',
          x: 20,
          y: 50,
          type: 'DESTINATION',
          label: 'Cardiología',
        ),
      ],
    ),
  ],
  links: const [
    MapLink(
      id: 'l1',
      sourceNodeId: 'a',
      targetNodeId: 'd',
      type: 'CORRIDOR',
      bidirectional: true,
    ),
    MapLink(
      id: 'l2',
      sourceNodeId: 'd',
      targetNodeId: 'b',
      type: 'DOORWAY',
      bidirectional: true,
    ),
    MapLink(
      id: 'l3',
      sourceNodeId: 'b',
      targetNodeId: 'e',
      type: 'CORRIDOR',
      bidirectional: true,
    ),
    MapLink(
      id: 'l4',
      sourceNodeId: 'e',
      targetNodeId: 'e2',
      type: 'ELEVATOR',
      bidirectional: true,
    ),
    MapLink(
      id: 'l5',
      sourceNodeId: 'e2',
      targetNodeId: 'goal',
      type: 'CORRIDOR',
      bidirectional: false,
    ),
    // Approved in the graph but drawn straight through the solid wall.
    MapLink(
      id: 'bad',
      sourceNodeId: 'a',
      targetNodeId: 'off',
      type: 'CORRIDOR',
      bidirectional: true,
    ),
  ],
);

RouteNode node(String id) => switch (id) {
  'a' => const RouteNode('a', 'f1', 'p1', 10, 30),
  'd' => const RouteNode('d', 'f1', 'p1', 50, 30),
  'b' => const RouteNode('b', 'f1', 'p1', 80, 30),
  'e' => const RouteNode('e', 'f1', 'p1', 90, 50),
  'off' => const RouteNode('off', 'f1', 'p1', 80, 10),
  'e2' => const RouteNode('e2', 'f2', 'p2', 90, 50),
  'goal' => const RouteNode('goal', 'f2', 'p2', 20, 50),
  _ => throw ArgumentError(id),
};

PublishedRoute route(
  List<String> ids, {
  String version = 'v1',
  List<String?> links = const [],
  List<String?> kinds = const [],
}) => PublishedRoute(
  siteId: 'site',
  modelVersionId: version,
  nodes: ids.map(node).toList(),
  linkIds: links,
  legKinds: kinds,
);

/// Route from the access to Cardiología on floor 2 through the door and elevator.
PublishedRoute multiFloorRoute() => route(
  ['a', 'd', 'b', 'e', 'e2', 'goal'],
  links: ['l1', 'l2', 'l3', 'l4', 'l5'],
  kinds: ['CORRIDOR', 'DOORWAY', 'CORRIDOR', 'ELEVATOR', 'CORRIDOR'],
);

IndoorPosition here(String id, {bool reliable = true}) {
  final n = node(id);
  return IndoorPosition(
    siteId: 'site',
    floorId: n.floorId,
    nodeId: n.id,
    modelVersionId: 'v1',
    planVersionId: n.planVersionId,
    x: n.x,
    y: n.y,
    observedAt: DateTime.utc(2026, 11, 29),
    reliable: reliable,
  );
}
