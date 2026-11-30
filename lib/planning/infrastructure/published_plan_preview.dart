import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../shared/infrastructure/config/api_configuration.dart';

class PublishedPlanPreview {
  const PublishedPlanPreview(this.client, this.configuration);

  final http.Client client;
  final ApiConfiguration configuration;

  Future<Uint8List?> load(
    String siteId,
    String modelVersion,
    String planId,
  ) async {
    final site = Uri.encodeComponent(siteId);
    final model = Uri.encodeComponent(modelVersion);
    final plan = Uri.encodeComponent(planId);
    try {
      final response = await client
          .get(
            configuration.baseUrl.resolve(
              '/api/v1/sites/$site/published-map/$model/plans/$plan/preview',
            ),
          )
          .timeout(const Duration(seconds: 12));
      return response.statusCode == 200 &&
              response.headers['content-type']?.startsWith('image/png') == true
          ? response.bodyBytes
          : null;
    } catch (_) {
      return null;
    }
  }
}
