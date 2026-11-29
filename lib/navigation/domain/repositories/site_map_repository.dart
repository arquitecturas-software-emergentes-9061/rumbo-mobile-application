import '../entities/indoor_site_map.dart';

/// Source of the approved geometry the 2D map draws for a site.
abstract class SiteMapRepository {
  Future<IndoorSiteMap> load(String siteId);
}
