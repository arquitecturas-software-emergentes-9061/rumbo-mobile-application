import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/shared/infrastructure/config/api_configuration.dart';

void main() {
  Uri resolve({
    String configured = '',
    bool release = false,
    bool web = false,
  }) => ApiConfiguration.resolve(
    configured: configured,
    release: release,
    web: web,
  ).baseUrl;

  test('the installed app talks to the production API', () {
    expect(
      resolve(release: true),
      Uri.parse('https://rumbo-api-demo.onrender.com'),
    );
  });

  test('debug builds use the local API', () {
    expect(resolve(), Uri.parse('http://10.0.2.2:8080'));
    expect(resolve(web: true), Uri.parse('http://localhost:8080'));
  });

  test('an explicit URL always wins', () {
    expect(
      resolve(configured: 'https://staging.example.test', release: true),
      Uri.parse('https://staging.example.test'),
    );
  });

  test('rejects a URL without scheme or host', () {
    expect(() => resolve(configured: 'rumbo'), throwsArgumentError);
  });
}
