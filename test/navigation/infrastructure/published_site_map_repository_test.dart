import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_site_map.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/repositories/published_site_map_repository.dart';
import 'package:rumbo_mobile_application/planning/application/published_model_sync_service.dart';
import '../../planning/published_model_fixture.dart';
import '../../planning/published_model_sync_cubit_test.dart'
    show TestModelRepository;

void main() {
  test(
    'translates the published model into floors, walls with doors and links',
    () {
      final map = PublishedSiteMapRepository.translate(publishedModel());
      expect(map.siteId, 'site');
      expect(map.modelVersionId, 'v1');
      final floor = map.floor('floor', 'plan')!;
      expect(floor.name, 'Primer piso');
      expect((floor.width, floor.height, floor.metersPerUnit), (100, 80, .5));
      expect(floor.walls.single.segment, const MapSegment(0, 0, 100, 0));
      expect(floor.walls.single.openings, [(.1, .2)]);
      expect(floor.points.map((p) => (p.id, p.label)), [
        ('a', null),
        ('b', 'Recepción'),
      ]);
      expect(map.link('link', 'b', 'a')?.type, 'CORRIDOR');
    },
  );

  test('loads through the synchronization of Planning', () async {
    final repository = TestModelRepository()
      ..read = (site) async => publishedModel(site: site, version: 'v7');
    final map = await PublishedSiteMapRepository(
      PublishedModelSyncService(repository),
    ).load('site');
    expect(map.modelVersionId, 'v7');
  });
}
