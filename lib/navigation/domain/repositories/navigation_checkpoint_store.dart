import '../entities/indoor_navigation.dart';

class NavigationCheckpoint {
  const NavigationCheckpoint({
    required this.sessionId,
    required this.target,
    required this.route,
    required this.reachedIndex,
  });

  final String sessionId;
  final NavigationTarget target;
  final PublishedRoute route;
  final int reachedIndex;
}

abstract interface class NavigationCheckpointStore {
  Future<NavigationCheckpoint?> read(String owner);
  Future<void> write(String owner, NavigationCheckpoint? checkpoint);
}
