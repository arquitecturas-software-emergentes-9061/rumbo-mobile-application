import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_site_map.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/route_map_service.dart';
import '../map_fixtures.dart';

void main() {
  const service = RouteMapService();

  group('wall pieces', () {
    test('a door leaves an opening between two solid parts', () {
      final pieces = RouteMapService.wallPieces(
        const MapWall('w', MapSegment(50, 0, 50, 60), openings: [(0.4, 0.6)]),
      );
      expect(pieces.solid, const [
        MapSegment(50, 0, 50, 24),
        MapSegment(50, 36, 50, 60),
      ]);
      expect(pieces.openings, const [MapSegment(50, 24, 50, 36)]);
    });

    test('overlapping and out of range openings are merged and clamped', () {
      final pieces = RouteMapService.wallPieces(
        const MapWall(
          'w',
          MapSegment(0, 0, 100, 0),
          openings: [(0.5, 0.7), (-0.2, 0.1), (0.6, 0.8), (0.9, 0.9)],
        ),
      );
      expect(pieces.solid, const [
        MapSegment(10, 0, 50, 0),
        MapSegment(80, 0, 100, 0),
      ]);
      expect(pieces.openings.length, 3);
    });

    test('a wall without doors is solid end to end', () {
      final pieces = RouteMapService.wallPieces(
        const MapWall('w', MapSegment(0, 0, 10, 0)),
      );
      expect(pieces.solid, const [MapSegment(0, 0, 10, 0)]);
      expect(pieces.openings, isEmpty);
    });
  });

  group('crossing', () {
    test('detects a segment that goes through a wall', () {
      expect(
        RouteMapService.crosses(
          const MapSegment(0, 5, 10, 5),
          const MapSegment(5, 0, 5, 10),
        ),
        isTrue,
      );
    });

    test('touching a wall end or walking along it is not crossing', () {
      const wall = MapSegment(5, 0, 5, 10);
      expect(
        RouteMapService.crosses(const MapSegment(0, 10, 5, 10), wall),
        isFalse,
      );
      expect(
        RouteMapService.crosses(const MapSegment(5, 2, 5, 8), wall),
        isFalse,
      );
      expect(
        RouteMapService.crosses(const MapSegment(0, 12, 10, 12), wall),
        isFalse,
      );
    });
  });

  group('route drawing', () {
    test('draws the legs that pass through the door and keeps their order', () {
      final drawing = service.plan(multiFloorRoute(), siteMap());
      expect(drawing.complete, isTrue);
      expect(drawing.on('f1', 'p1').map((leg) => leg.index), [0, 1, 2]);
      expect(drawing.on('f2', 'p2').map((leg) => leg.index), [4]);
      expect(drawing.legs.map((leg) => leg.kind), [
        'CORRIDOR',
        'DOORWAY',
        'CORRIDOR',
        'CORRIDOR',
      ]);
    });

    test('a floor change is not drawn as a line and keeps its elevator', () {
      final drawing = service.plan(multiFloorRoute(), siteMap());
      expect(drawing.changes.single.index, 3);
      expect(drawing.changes.single.kind, 'ELEVATOR');
      expect(drawing.changes.single.from.floorId, 'f1');
      expect(drawing.changes.single.to.floorId, 'f2');
      expect(drawing.legs.any((leg) => leg.index == 3), isFalse);
      expect(drawing.floors, [('f1', 'p1'), ('f2', 'p2')]);
    });

    test('never draws a leg that crosses a solid wall', () {
      final drawing = service.plan(
        route(['a', 'off'], links: ['bad']),
        siteMap(),
      );
      expect(drawing.legs, isEmpty);
      expect(drawing.rejected, {0: LegRejection.crossesWall});
    });

    test('never draws a direct line between nodes that are not connected', () {
      final drawing = service.plan(route(['a', 'b']), siteMap());
      expect(drawing.legs, isEmpty);
      expect(drawing.rejected, {0: LegRejection.unknownLink});
    });

    test('rejects a link id that does not join the leg ends', () {
      final drawing = service.plan(route(['a', 'd'], links: ['l3']), siteMap());
      expect(drawing.rejected, {0: LegRejection.unknownLink});
    });

    test('respects one-way connections', () {
      final drawing = service.plan(
        route(['goal', 'e2'], links: ['l5']),
        siteMap(),
      );
      expect(drawing.rejected, {0: LegRejection.unknownLink});
    });

    test('matches connections by their ends when the API omits link ids', () {
      final drawing = service.plan(route(['a', 'd', 'b']), siteMap());
      expect(drawing.complete, isTrue);
      expect(drawing.legs.length, 2);
    });

    test('draws nothing from another model version', () {
      final drawing = service.plan(multiFloorRoute(), siteMap(version: 'v2'));
      expect(drawing.legs, isEmpty);
      expect(drawing.rejected.values.toSet(), {LegRejection.modelVersion});
    });

    test('rejects legs on a plan that is not published', () {
      final drawing = service.plan(
        PublishedRoute(
          siteId: 'site',
          modelVersionId: 'v1',
          nodes: const [
            RouteNode('a', 'f1', 'p-old', 10, 30),
            RouteNode('d', 'f1', 'p-old', 50, 30),
          ],
        ),
        siteMap(),
      );
      expect(drawing.rejected, {0: LegRejection.unknownFloor});
    });
  });
}
