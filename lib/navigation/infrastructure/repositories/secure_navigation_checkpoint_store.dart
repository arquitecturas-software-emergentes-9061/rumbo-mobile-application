import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/entities/indoor_navigation.dart';
import '../../domain/repositories/navigation_checkpoint_store.dart';

class SecureNavigationCheckpointStore implements NavigationCheckpointStore {
  const SecureNavigationCheckpointStore(this.storage);
  final FlutterSecureStorage storage;

  String _key(String owner) => 'rumbo.navigation.checkpoint.v1.$owner';

  @override
  Future<NavigationCheckpoint?> read(String owner) async {
    final raw = await storage.read(key: _key(owner));
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final site = data['site'] as String;
      final target = NavigationTarget(
        siteId: site,
        nodeId: data['destination'] as String,
        name: data['name'] as String,
        preferences: MobilityPreferences(
          accessibleOnly: data['accessibleOnly'] == true,
          avoidStairs: data['avoidStairs'] == true,
          prioritizeElevators: data['prioritizeElevators'] == true,
        ),
      );
      final route = PublishedRoute(
        siteId: site,
        modelVersionId: data['version'] as String,
        nodes: [
          for (final node in data['nodes'] as List)
            RouteNode(
              node[0] as String,
              node[1] as String,
              node[2] as String,
              (node[3] as num).toDouble(),
              (node[4] as num).toDouble(),
            ),
        ],
        legMeters: (data['meters'] as List)
            .map((value) => (value as num?)?.toDouble())
            .toList(),
        linkIds: (data['links'] as List).cast<String?>(),
        legKinds: (data['kinds'] as List).cast<String?>(),
      );
      final reached = data['reached'] as int;
      final session = data['session'] as String;
      if (session.isEmpty ||
          route.nodes.last.id != target.nodeId ||
          reached < 0 ||
          reached >= route.nodes.length - 1) {
        return null;
      }
      return NavigationCheckpoint(
        sessionId: session,
        target: target,
        route: route,
        reachedIndex: reached,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String owner, NavigationCheckpoint? checkpoint) async {
    final key = _key(owner);
    if (checkpoint == null) {
      await storage.write(key: key, value: null);
      return;
    }
    final route = checkpoint.route;
    final target = checkpoint.target;
    await storage.write(
      key: key,
      value: jsonEncode({
        'session': checkpoint.sessionId,
        'site': target.siteId,
        'destination': target.nodeId,
        'name': target.name,
        'accessibleOnly': target.preferences.accessibleOnly,
        'avoidStairs': target.preferences.avoidStairs,
        'prioritizeElevators': target.preferences.prioritizeElevators,
        'version': route.modelVersionId,
        'reached': checkpoint.reachedIndex,
        'nodes': [
          for (final node in route.nodes)
            [node.id, node.floorId, node.planVersionId, node.x, node.y],
        ],
        'meters': route.legMeters,
        'links': route.linkIds,
        'kinds': route.legKinds,
      }),
    );
  }
}
