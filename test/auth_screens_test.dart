import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rumbo_mobile_application/iam/application/session_facade.dart';
import 'package:rumbo_mobile_application/iam/infrastructure/secure_session_storage.dart';
import 'package:rumbo_mobile_application/iam/presentation/auth_screens.dart';
import 'package:rumbo_mobile_application/injections.dart';
import 'package:rumbo_mobile_application/profiles/infrastructure/guest_route_preferences_store.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/home/home_screen.dart';
import 'package:rumbo_mobile_application/shared/infrastructure/navigation/router.dart';
import 'session_test.dart' show MemoryStorage, facade, ok, seed, tokens;

void main() {
  Future<void> show(
    WidgetTester tester,
    SessionFacade session, {
    bool signUp = false,
  }) => tester.pumpWidget(
    MaterialApp(
      home: AuthScreen(session: session, signUp: signUp),
    ),
  );
  Future<void> submit(WidgetTester tester, {bool signUp = false}) async {
    final button = find.widgetWithText(
      FilledButton,
      signUp ? 'CREAR CUENTA →' : 'Iniciar sesión',
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('welcome has both actions', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WelcomeScreen()));
    expect(find.widgetWithText(FilledButton, 'Iniciar sesión'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Crear cuenta'), findsOneWidget);
  });

  testWidgets(
    'guest Profile saves preferences on the device without signing in',
    (tester) async {
      addTearDown(serviceLocator.reset);
      await setupDependencies();
      serviceLocator.allowReassignment = true;
      final storage = MemoryStorage();
      final client = MockClient(
        (_) async => throw StateError('Guest settings must not use the API'),
      );
      serviceLocator.registerSingleton<FlutterSecureStorage>(storage);
      serviceLocator.registerSingleton<http.Client>(client);
      final session = facade(storage, client)..continueAsGuest();
      serviceLocator.registerSingleton<SessionFacade>(session);
      final router = buildRouter(session);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      router.go('/home');
      await tester.pumpAndSettle();
      expect(find.text('Avisos'), findsNothing);
      await tester.tap(find.text('Perfil'));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/profile');
      expect(find.text('Modo invitado'), findsOneWidget);
      for (final option in ['Evitar escaleras', 'Indicaciones por voz']) {
        await tester.tap(find.text(option));
        await tester.pumpAndSettle();
      }
      final saved = await GuestRoutePreferencesStore(storage).read();
      expect(saved.avoidStairs, isTrue);
      expect(saved.voiceGuidance, isTrue);
      expect(session.state, isA<GuestSession>());
    },
  );

  testWidgets('guest cannot open BLE calibration even through its path', (
    tester,
  ) async {
    addTearDown(serviceLocator.reset);
    await setupDependencies();
    serviceLocator.allowReassignment = true;
    final session = facade(
      MemoryStorage(),
      MockClient((_) async => http.Response('{}', 503)),
    );
    serviceLocator.registerSingleton<SessionFacade>(session);
    session.continueAsGuest();
    final router = buildRouter(session);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.go('/developer/ble');
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/home');
    expect(find.text('Calibrar ubicación'), findsNothing);
  });

  testWidgets('sign-in opens Home before route preferences are configured', (
    tester,
  ) async {
    addTearDown(serviceLocator.reset);
    await setupDependencies();
    serviceLocator.allowReassignment = true;
    final client = MockClient(
      (request) async => switch (request.url.path) {
        '/api/v1/auth/sign-in' => ok(tokens()),
        '/api/v1/profiles/me/preferences' => ok({'configured': false}),
        _ => http.Response('{}', 503),
      },
    );
    final memory = MemoryStorage();
    final session = facade(memory, client);
    serviceLocator.registerSingleton<FlutterSecureStorage>(memory);
    serviceLocator.registerSingleton<SessionFacade>(session);
    serviceLocator.registerSingleton<http.Client>(client);
    await session.restore();
    final router = buildRouter(session);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.tap(find.widgetWithText(FilledButton, 'Iniciar sesión'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'ana@example.test',
    );
    await tester.enterText(find.byType(TextFormField).at(1), 'Password1');
    await submit(tester);
    expect(router.state.uri.path, '/home');
    expect(find.byType(HomeScreen), findsOneWidget);
    expect((session.state as Authenticated).profileConfigured, isFalse);
    router.go('/developer/ble');
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/home');
    expect(find.text('Calibrar ubicación'), findsNothing);
  });
  testWidgets(
    'sign in validates empty and malformed email, then shows credentials error',
    (tester) async {
      final session = facade(
        MemoryStorage(),
        MockClient((_) async => http.Response('{}', 401)),
      );
      await show(tester, session);
      await submit(tester);
      expect(find.text('Ingresa tu correo electrónico.'), findsOneWidget);
      expect(find.text('Ingresa tu contraseña.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(0), 'invalid');
      await submit(tester);
      expect(find.text('Ingresa un correo válido.'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'ana@example.test',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'Password1');
      await submit(tester);
      expect(
        find.text('El correo o la contraseña son incorrectos.'),
        findsOneWidget,
      );
    },
  );
  testWidgets('expired session shows notice and prefilled email', (
    tester,
  ) async {
    final memory = MemoryStorage();
    await seed(memory);
    final session = facade(
      memory,
      MockClient((_) async => http.Response('{}', 401)),
    );
    await session.restore();
    await show(tester, session);
    expect(
      find.text('Tu sesión expiró. Inicia sesión de nuevo.'),
      findsOneWidget,
    );
    expect(find.text('ana@example.test'), findsOneWidget);
  });
  testWidgets('registration requires name, password policy and terms', (
    tester,
  ) async {
    var requests = 0;
    final session = facade(
      MemoryStorage(),
      MockClient((_) async {
        requests++;
        return http.Response('{}', 500);
      }),
    );
    await show(tester, session, signUp: true);
    await submit(tester, signUp: true);
    expect(find.text('Ingresa tu nombre completo.'), findsOneWidget);
    expect(
      find.text('Debes aceptar los términos y la política de privacidad.'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextFormField).at(0), 'Ana');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'ana@example.test',
    );
    for (final password in ['Ab1', 'password1', 'Password']) {
      await tester.enterText(find.byType(TextFormField).at(2), password);
      await submit(tester, signUp: true);
      expect(
        find.text('Usa 8 caracteres, 1 mayúscula y 1 número.'),
        findsOneWidget,
      );
    }
    await tester.enterText(find.byType(TextFormField).at(2), 'Password1');
    await submit(tester, signUp: true);
    expect(requests, 0);
    await tester.ensureVisible(find.byType(Checkbox));
    await tester.tap(find.byType(Checkbox));
    await submit(tester, signUp: true);
    expect(requests, 1);
  });
  testWidgets(
    'after another account signed out, sign-up starts empty and sign-in keeps the last email',
    (tester) async {
      // Sign-out clears the tokens but keeps the last email in storage.
      final memory = MemoryStorage();
      await memory.write(
        key: SecureSessionStorage.key,
        value: jsonEncode({'email': 'previa@example.test'}),
      );
      final session = facade(
        memory,
        MockClient((_) async => throw StateError('No request expected')),
      );
      await session.restore();
      expect((session.state as Unauthenticated).firstVisit, isFalse);
      expect(session.email, 'previa@example.test');
      final router = buildRouter(session);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);

      String emailField() => tester
          .widget<TextField>(
            find.descendant(
              of: find.widgetWithText(TextFormField, 'Correo electrónico *'),
              matching: find.byType(TextField),
            ),
          )
          .controller!
          .text;

      await tester.tap(find.widgetWithText(OutlinedButton, 'Crear cuenta'));
      await tester.pumpAndSettle();
      expect(find.text('Crear cuenta'), findsWidgets);
      expect(emailField(), isEmpty);
      expect(find.text('previa@example.test'), findsNothing);

      router.go('/welcome');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Iniciar sesión'));
      await tester.pumpAndSettle();
      expect(emailField(), 'previa@example.test');

      // Returning to registration still starts empty.
      router.go('/welcome');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Crear cuenta'));
      await tester.pumpAndSettle();
      expect(emailField(), isEmpty);
    },
  );
}
