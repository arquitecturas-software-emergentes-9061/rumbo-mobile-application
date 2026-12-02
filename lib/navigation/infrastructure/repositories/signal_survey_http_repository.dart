import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../shared/infrastructure/config/api_configuration.dart';
import '../../domain/repositories/signal_survey_repository.dart';
import '../../domain/services/rssi_window_service.dart';

class SignalSurveyHttpRepository implements SignalSurveyRepository {
  const SignalSurveyHttpRepository(this.client, this.configuration);

  final http.Client client;
  final ApiConfiguration configuration;

  Uri _surveysUri(String siteId) => configuration.baseUrl.resolve(
    '/api/v1/navigation/sites/${Uri.encodeComponent(siteId)}/signal-surveys',
  );

  @override
  Future<Set<String>> measuredNodes(
    String siteId,
    String modelVersionId,
  ) async {
    final response = await client
        .get(_surveysUri(siteId))
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw const FormatException('No se pudo consultar la calibración.');
    }
    final surveys = jsonDecode(response.body) as List;
    return {
      for (final survey in surveys.cast<Map<String, dynamic>>())
        if (survey['active'] == true &&
            survey['modelVersionId'] == modelVersionId)
          survey['nodeId'] as String,
    };
  }

  @override
  Future<void> register({
    required String siteId,
    required String modelVersionId,
    required String floorId,
    required String nodeId,
    required DateTime capturedAt,
    required List<FilteredBeacon> signals,
  }) async {
    final uri = _surveysUri(siteId);
    final response = await client
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'modelVersionId': modelVersionId,
            'floorId': floorId,
            'nodeId': nodeId,
            'capturedAt': capturedAt.toUtc().toIso8601String(),
            'signals': [
              for (final signal in signals)
                {
                  'uuid': signal.id.uuid,
                  'major': signal.id.major,
                  'minor': signal.id.minor,
                  'rssiDbm': signal.rssi,
                  'sampleCount': signal.count,
                  'dispersionDb': signal.filteredDeviation,
                },
            ],
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 201) return;
    throw FormatException(switch (response.statusCode) {
      401 => 'Vuelve a iniciar sesión para guardar la medición.',
      403 => 'Tu cuenta no puede guardar mediciones para esta sede.',
      409 =>
        'El mapa cambió. Pulsa Actualizar plano e inventario y repite la captura.',
      400 || 422 =>
        'La captura no coincide con el mapa, el inventario o la calidad requerida.',
      _ => 'El servidor no pudo guardar la medición.',
    });
  }
}
