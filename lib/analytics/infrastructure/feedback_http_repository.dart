import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../iam/domain/session.dart';
import '../../shared/infrastructure/config/api_configuration.dart';
import '../domain/feedback.dart';
import '../domain/feedback_repository.dart';
import '../domain/navigation_session.dart';

/// Adapter of the Analytics API (`/api/v1/analytics`).
///
/// [client] must be the `AuthorizedClient` of IAM: it adds the access token
/// and renews the session once on a `401`.
class FeedbackHttpRepository implements FeedbackRepository {
  FeedbackHttpRepository(
    this.client,
    this.configuration, {
    this.timeout = const Duration(seconds: 15),
  });

  final http.Client client;
  final ApiConfiguration configuration;
  final Duration timeout;

  @override
  Future<void> sendEvents(NavigationSession session) =>
      _post('navigation-events', {'events': session.events});

  @override
  Future<void> send(FeedbackSubmission submission) =>
      _post(submission.kind.path, submission.body);

  Future<void> _post(String path, Map<String, Object?> body) async {
    final http.Response response;
    try {
      response = await client
          .post(
            configuration.baseUrl.resolve('/api/v1/analytics/$path'),
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on SessionFailure catch (error) {
      final status = error.status;
      throw FeedbackFailure(
        status != null && status >= 500
            ? FeedbackFailureKind.unavailable
            : FeedbackFailureKind.sessionExpired,
      );
    } on Exception {
      throw const FeedbackFailure(FeedbackFailureKind.offline);
    }
    final status = response.statusCode;
    if (status >= 200 && status < 300) return;
    throw FeedbackFailure(switch ((status, _code(response))) {
      (401, _) => FeedbackFailureKind.sessionExpired,
      (408 || 429 || >= 500, _) => FeedbackFailureKind.unavailable,
      (_, 'SESSION_ALREADY_RATED') => FeedbackFailureKind.alreadyRated,
      (_, 'SESSION_NOT_FINISHED' || 'SESSION_SITE_MISMATCH') =>
        FeedbackFailureKind.sessionUnknown,
      (_, 'INVALID_FEEDBACK_LOCATION') => FeedbackFailureKind.invalidLocation,
      _ => FeedbackFailureKind.rejected,
    });
  }

  static Object? _code(http.Response response) {
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      return data is Map ? data['code'] : null;
    } on FormatException {
      return null;
    }
  }
}
