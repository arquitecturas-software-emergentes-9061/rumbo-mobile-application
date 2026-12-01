enum SpeechAvailability {
  ready,
  noEngine,
  noLanguage,

  /// The engine was there, but it failed.
  failed,

  /// The platform has no voice guidance.
  unsupported,
}

enum SpeechResult { done, interrupted, error }

class SpeechEvent {
  const SpeechEvent(this.id, this.result);
  final String id;
  final SpeechResult result;
}

/// Voice of the device.
abstract interface class SpeechEngine {
  /// How each instruction ended.
  Stream<SpeechEvent> get events;

  Future<SpeechAvailability> prepare();

  /// Speaks [text] now, replacing what was being spoken. Throws if it cannot.
  Future<void> speak(String id, String text);

  Future<void> stop();
}

/// Screen reader of the device (TalkBack).
abstract interface class ScreenReader {
  bool get active;
  Stream<bool> get changes;
}
