import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/beacon_identifier.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/rssi_window_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/repositories/signal_survey_http_repository.dart';
import 'package:rumbo_mobile_application/shared/infrastructure/config/api_configuration.dart';

void main() {
  test(
    'calibration progress counts distinct active points in the current map',
    () async {
      final repository = SignalSurveyHttpRepository(
        MockClient((request) async {
          expect(request.method, 'GET');
          expect(
            request.url.path,
            '/api/v1/navigation/sites/site/signal-surveys',
          );
          return http.Response(
            jsonEncode([
              {'active': true, 'modelVersionId': 'current', 'nodeId': 'a'},
              {'active': true, 'modelVersionId': 'current', 'nodeId': 'a'},
              {'active': true, 'modelVersionId': 'current', 'nodeId': 'b'},
              {'active': false, 'modelVersionId': 'current', 'nodeId': 'c'},
              {'active': true, 'modelVersionId': 'previous', 'nodeId': 'd'},
            ]),
            200,
          );
        }),
        ApiConfiguration(baseUrl: Uri.parse('http://localhost:8080')),
      );
      expect(await repository.measuredNodes('site', 'current'), {'a', 'b'});
    },
  );
  test(
    'sends the selected published node and filtered signal statistics',
    () async {
      final now = DateTime.utc(2026, 11, 30);
      const uuid = '11111111-1111-1111-1111-111111111111';
      final repository = SignalSurveyHttpRepository(
        MockClient((request) async {
          expect(request.method, 'POST');
          expect(
            request.url.path,
            '/api/v1/navigation/sites/site/signal-surveys',
          );
          expect(jsonDecode(request.body), {
            'modelVersionId': 'version',
            'floorId': 'floor',
            'nodeId': 'node',
            'capturedAt': now.toIso8601String(),
            'signals': [
              for (final minor in [1, 2])
                {
                  'uuid': uuid,
                  'major': 1,
                  'minor': minor,
                  'rssiDbm': -60.0,
                  'sampleCount': 8,
                  'dispersionDb': 1.5,
                },
            ],
          });
          return http.Response('{}', 201);
        }),
        ApiConfiguration(baseUrl: Uri.parse('http://localhost:8080')),
      );
      await repository.register(
        siteId: 'site',
        modelVersionId: 'version',
        floorId: 'floor',
        nodeId: 'node',
        capturedAt: now,
        signals: [
          for (final minor in [1, 2])
            FilteredBeacon(
              BeaconIdentifier(uuid: uuid, major: 1, minor: minor),
              -60,
              2,
              1.5,
              8,
              now,
            ),
        ],
      );
    },
  );
}
