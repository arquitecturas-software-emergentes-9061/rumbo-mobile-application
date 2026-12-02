import '../services/rssi_window_service.dart';

abstract class SignalSurveyRepository {
  Future<Set<String>> measuredNodes(String siteId, String modelVersionId);

  Future<void> register({
    required String siteId,
    required String modelVersionId,
    required String floorId,
    required String nodeId,
    required DateTime capturedAt,
    required List<FilteredBeacon> signals,
  });
}
