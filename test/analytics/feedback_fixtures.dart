import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rumbo_mobile_application/analytics/application/feedback_outbox.dart';
import 'package:rumbo_mobile_application/analytics/domain/feedback.dart';
import 'package:rumbo_mobile_application/analytics/domain/navigation_session.dart';
import 'package:rumbo_mobile_application/analytics/infrastructure/feedback_http_repository.dart';
import 'package:rumbo_mobile_application/analytics/infrastructure/secure_feedback_store.dart';
import 'package:rumbo_mobile_application/shared/infrastructure/config/api_configuration.dart';

final start = DateTime.utc(2026, 12, 1, 15);

const location = IncidentLocation(floorId: 'f', nodeId: 'a', x: 3, y: 4);

NavigationSession trip({String id = 's1', bool finished = true}) {
  final session = NavigationSession(
    id: id,
    siteId: 'site',
    destinationNodeId: 'b',
    destinationName: 'Consulta',
    startedAt: start,
  );
  return finished
      ? session.finish(start.add(const Duration(seconds: 90)), arrived: true)
      : session;
}

FeedbackSubmission rating({String id = 'r1', String session = 's1'}) =>
    FeedbackSubmission.rating(
      id: id,
      session: trip(id: session),
      score: 5,
    );

FeedbackSubmission incident({
  String id = 'i1',
  IncidentLocation? at = location,
}) => FeedbackSubmission.incident(
  id: id,
  siteId: 'site',
  category: IncidentCategory.blockedPath,
  location: at,
);

class MemoryStorage extends FlutterSecureStorage {
  MemoryStorage();
  final values = <String, String>{};
  bool failing = false;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => failing ? throw StateError('storage') : values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failing) throw StateError('storage');
    value == null ? values.remove(key) : values[key] = value;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failing) throw StateError('storage');
    values.remove(key);
  }
}

/// Analytics API whose answers the test decides; by default it accepts all.
class Api {
  final calls = <(String path, Map<String, dynamic> body)>[];
  Future<http.Response> Function(String path, Map<String, dynamic> body)?
  answer;

  List<String> get paths => [for (final call in calls) call.$1];
  List<Map<String, dynamic>> bodies(String path) => [
    for (final call in calls)
      if (call.$1 == path) call.$2,
  ];

  late final http.Client client = MockClient((request) async {
    final path = request.url.path.split('/').last;
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    calls.add((path, body));
    return await answer?.call(path, body) ?? http.Response('{}', 201);
  });

  void offline() => answer = (_, _) async => throw http.ClientException('off');
  void online() => answer = null;

  /// Fails only [path] with [status] and [code].
  void fail(String path, int status, [String code = 'ERROR']) =>
      answer = (called, _) async => called == path
          ? http.Response(jsonEncode({'code': code}), status)
          : http.Response('{}', 201);
}

class Device {
  Device({this.account = 'ana'});
  String? account;
  final api = Api();
  final storage = MemoryStorage();
  late FeedbackOutbox outbox = open();

  /// What the app builds when it starts.
  FeedbackOutbox open() => outbox = FeedbackOutbox(
    FeedbackHttpRepository(
      api.client,
      ApiConfiguration(baseUrl: Uri.parse('https://example.test')),
      timeout: const Duration(milliseconds: 50),
    ),
    SecureFeedbackStore(storage),
    account: () => account,
  );
}
