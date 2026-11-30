import 'package:flutter/foundation.dart';

class ApiConfiguration {
  const ApiConfiguration({required this.baseUrl});

  final Uri baseUrl;

  /// API that release builds use when no `RUMBO_API_BASE_URL` is given.
  static const productionUrl = 'https://rumbo-api-demo.onrender.com';

  factory ApiConfiguration.fromEnvironment() => ApiConfiguration.resolve(
    configured: const String.fromEnvironment('RUMBO_API_BASE_URL'),
    release: kReleaseMode,
    web: kIsWeb,
  );

  /// `RUMBO_API_BASE_URL` wins. Otherwise a release build (the APK people
  /// install) talks to production, and a debug build to the local API: the
  /// host machine seen from the Android emulator, or localhost on the web.
  factory ApiConfiguration.resolve({
    required String configured,
    required bool release,
    required bool web,
  }) {
    final value = configured.isNotEmpty
        ? configured
        : release
        ? productionUrl
        : web
        ? 'http://localhost:8080'
        : 'http://10.0.2.2:8080';
    final uri = Uri.parse(value);
    if (!uri.hasScheme || uri.host.isEmpty) {
      throw ArgumentError.value(value, 'RUMBO_API_BASE_URL', 'URL inválida');
    }
    return ApiConfiguration(baseUrl: uri);
  }
}
