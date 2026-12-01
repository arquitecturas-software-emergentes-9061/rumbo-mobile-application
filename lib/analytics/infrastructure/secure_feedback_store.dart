import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/feedback.dart';
import '../domain/feedback_repository.dart';
import '../domain/navigation_session.dart';

/// Encrypted outbox of each account. A content that cannot be read is set
/// aside instead of being overwritten.
class SecureFeedbackStore implements FeedbackStore {
  SecureFeedbackStore(this.storage);

  final FlutterSecureStorage storage;

  static String key(String account) => 'rumbo.visitor.feedback.$account';

  @override
  Future<OutboxContent> read(String account) async {
    final value = await storage.read(key: key(account));
    if (value == null) return OutboxContent();
    try {
      final data = jsonDecode(value) as Map;
      return OutboxContent(
        sessions: [
          for (final item in data['sessions'] as List)
            NavigationSession.fromJson(Map<String, dynamic>.from(item as Map)),
        ],
        feedback: [
          for (final item in data['feedback'] as List)
            FeedbackSubmission.fromJson(Map<String, dynamic>.from(item as Map)),
        ],
      );
    } catch (_) {
      await storage.write(key: '${key(account)}.unreadable', value: value);
      await storage.delete(key: key(account));
      return OutboxContent();
    }
  }

  @override
  Future<void> write(String account, OutboxContent content) =>
      content.sessions.isEmpty && content.feedback.isEmpty
      ? storage.delete(key: key(account))
      : storage.write(
          key: key(account),
          value: jsonEncode({
            'sessions': [for (final item in content.sessions) item.toJson()],
            'feedback': [for (final item in content.feedback) item.toJson()],
          }),
        );
}
