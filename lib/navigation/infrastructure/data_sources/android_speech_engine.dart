import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/repositories/speech_engine.dart';

/// Android text to speech, through the native channel.
class AndroidSpeechEngine implements SpeechEngine {
  AndroidSpeechEngine({this.timeout = const Duration(seconds: 30)}) {
    if (_supported) _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('com.uitopic.rumbo/tts');

  /// An engine that never answers counts as absent.
  final Duration timeout;
  final _events = StreamController<SpeechEvent>.broadcast();

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Stream<SpeechEvent> get events => _events.stream;

  Future<void> _onCall(MethodCall call) async {
    final arguments = call.arguments;
    if (call.method != 'event' || arguments is! Map) return;
    final id = arguments['id'];
    final result = SpeechResult.values.asNameMap()[arguments['type']];
    if (id is String && result != null) _events.add(SpeechEvent(id, result));
  }

  @override
  Future<SpeechAvailability> prepare() async {
    if (!_supported) return SpeechAvailability.unsupported;
    try {
      final answer = await _channel
          .invokeMethod<String>('prepare')
          .timeout(timeout);
      return SpeechAvailability.values.asNameMap()[answer] ??
          SpeechAvailability.failed;
    } on Exception {
      return SpeechAvailability.noEngine;
    }
  }

  @override
  Future<void> speak(String id, String text) =>
      _channel.invokeMethod<void>('speak', {'id': id, 'text': text});

  @override
  Future<void> stop() async {
    if (_supported) await _channel.invokeMethod<void>('stop');
  }
}

/// TalkBack, as Android reports it. Flutter only knows about it after TalkBack
/// visits its views, when the voice would already be speaking over it.
class AndroidScreenReader implements ScreenReader {
  AndroidScreenReader() {
    if (!AndroidSpeechEngine._supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _set(call.arguments == true);
    });
    unawaited(_read());
  }

  static const _channel = MethodChannel('com.uitopic.rumbo/screen_reader');
  final _changes = StreamController<bool>.broadcast();
  bool _active = false, _notified = false;

  @override
  bool get active => _active;

  @override
  Stream<bool> get changes => _changes.stream;

  Future<void> _read() async {
    try {
      final value = await _channel.invokeMethod<bool>('active') ?? false;
      // A change notified meanwhile is newer.
      if (!_notified) _set(value, notified: false);
    } on Exception {
      // Without an answer the voice follows the preference of the visitor.
    }
  }

  void _set(bool value, {bool notified = true}) {
    _notified = _notified || notified;
    if (value == _active) return;
    _active = value;
    _changes.add(value);
  }
}
