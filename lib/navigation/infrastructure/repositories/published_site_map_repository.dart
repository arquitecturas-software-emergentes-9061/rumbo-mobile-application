import '../../../planning/application/published_model_sync_service.dart';
import '../../../planning/domain/published_indoor_model.dart';
import '../../domain/entities/indoor_site_map.dart';
import '../../domain/repositories/site_map_repository.dart';

/// Translates the model synchronized by Planning into Navigation's map terms.
class PublishedSiteMapRepository implements SiteMapRepository {
  const PublishedSiteMapRepository(this.sync);
  final PublishedModelSyncService sync;

  @override
  Future<IndoorSiteMap> load(String siteId) async =>
      translate(await sync.synchronize(siteId));

  static IndoorSiteMap translate(PublishedIndoorModel model) {
    final doorsByWall = <String, List<(double, double)>>{};
    for (final door in model.doors) {
      doorsByWall.putIfAbsent(door.wallId, () => []).add((door.from, door.to));
    }
    final labels = {
      for (final destination in model.destinations)
        destination.nodeId: destination.name,
    };
    return IndoorSiteMap(
      siteId: model.siteId,
      modelVersionId: model.versionId,
      floors: [
        for (final plan in model.plans)
          FloorMap(
            floorId: plan.floorId,
            planVersionId: plan.planVersionId,
            name: plan.name,
            width: plan.widthUnits,
            height: plan.heightUnits,
            metersPerUnit: plan.metersPerUnit,
            walls: [
              for (final wall in model.walls)
                if (wall.planVersionId == plan.planVersionId)
                  MapWall(
                    wall.id,
                    MapSegment(wall.x1, wall.y1, wall.x2, wall.y2),
                    openings: doorsByWall[wall.id] ?? const [],
                  ),
            ],
            points: [
              for (final node in model.nodes)
                if (node.planVersionId == plan.planVersionId)
                  MapPoint(
                    id: node.id,
                    x: node.x,
                    y: node.y,
                    type: node.type,
                    label: labels[node.id],
                  ),
            ],
          ),
      ],
      links: [
        for (final link in model.connections)
          MapLink(
            id: link.id,
            sourceNodeId: link.sourceNodeId,
            targetNodeId: link.targetNodeId,
            type: link.type,
            bidirectional: link.bidirectional,
          ),
      ],
    );
  }
}
