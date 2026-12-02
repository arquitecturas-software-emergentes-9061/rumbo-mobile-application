import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rumbo_mobile_application/injections.dart';
import 'package:rumbo_mobile_application/navigation/application/indoor_navigation_cubit.dart';
import 'package:rumbo_mobile_application/navigation/application/voice_guidance_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_site_map.dart';
import 'package:rumbo_mobile_application/navigation/domain/repositories/site_map_repository.dart';
import 'package:rumbo_mobile_application/navigation/domain/repositories/speech_engine.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/route_tracking_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/voice_instruction_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/android_speech_engine.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/ar_platform_bridge.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/navigation_ar_coordinator.dart';
import 'package:rumbo_mobile_application/navigation/presentation/widgets/voice_guidance_panel.dart';
import 'package:rumbo_mobile_application/profiles/domain/route_preferences.dart';
import 'package:rumbo_mobile_application/profiles/infrastructure/profile_repository.dart';
import 'package:rumbo_mobile_application/shared/infrastructure/config/api_configuration.dart';

import 'indoor_navigation_test.dart' show Repository, Scan;

class FakeEngine implements SpeechEngine {
  final controller = StreamController<SpeechEvent>.broadcast(sync: true);
  final spoken = <String>[];
  SpeechAvailability availability = SpeechAvailability.ready;
  int prepared = 0, stops = 0;
  bool failing = false;
  String? id;
  @override
  Stream<SpeechEvent> get events => controller.stream;
  @override
  Future<SpeechAvailability> prepare() async {
    prepared++;
    return availability;
  }

  @override
  Future<void> speak(String id, String text) async {
    if (failing) throw PlatformException(code: 'TTS_FAILED');
    this.id = id;
    spoken.add(text);
  }

  @override
  Future<void> stop() async => stops++;

  void end([SpeechResult result = SpeechResult.done]) =>
      controller.add(SpeechEvent(id!, result));
}

class FakeReader implements ScreenReader {
  final controller = StreamController<bool>.broadcast(sync: true);
  @override
  bool active = false;
  @override
  Stream<bool> get changes => controller.stream;
  void set(bool value) => controller.add(active = value);
}

class FakeMaps implements SiteMapRepository {
  bool failing = false;
  @override
  Future<IndoorSiteMap> load(String siteId) async {
    if (failing) throw StateError('offline');
    return IndoorSiteMap(
      siteId: siteId,
      modelVersionId: 'v',
      floors: [
        FloorMap(
          floorId: '2',
          planVersionId: 'p2',
          name: 'Segundo piso',
          width: 1,
          height: 1,
          metersPerUnit: 1,
        ),
      ],
    );
  }
}

class _ArBridge extends ArPlatformBridge {
  _ArBridge();
  final controller = StreamController<Map<Object?, Object?>>.broadcast();
  @override
  bool get isSupportedPlatform => true;
  @override
  Stream<Map<Object?, Object?>> get events => controller.stream;
  @override
  Future<void> openNavigation(String destination) async {}
  @override
  Future<void> send(String receiver, Object payload) async {}
  @override
  Future<void> updateHud(String status, int progress) async {}
  @override
  Future<void> suspend() async {}
}

const target = NavigationTarget(siteId: 's', nodeId: 'e', name: 'Rayos X');

/// a → b turns right to c, c takes the stairs to d, and d → e arrives.
PublishedRoute route({String version = 'v'}) => PublishedRoute(
  siteId: 's',
  modelVersionId: version,
  nodes: const [
    RouteNode('a', '1', 'p1', 0, 0),
    RouteNode('b', '1', 'p1', 10, 0),
    RouteNode('c', '1', 'p1', 10, 10),
    RouteNode('d', '2', 'p2', 10, 10),
    RouteNode('e', '2', 'p2', 20, 10),
  ],
  legKinds: const ['CORRIDOR', 'CORRIDOR', 'STAIRS', 'CORRIDOR'],
);

IndoorPosition position([String version = 'v']) => IndoorPosition(
  siteId: 's',
  floorId: '1',
  nodeId: 'a',
  modelVersionId: version,
  planVersionId: 'p1',
  x: 0,
  y: 0,
  observedAt: DateTime.utc(2026, 12),
  reliable: true,
  metersPerUnit: 1,
);

void main() {
  late FakeEngine engine;
  late FakeReader reader;
  late FakeMaps maps;
  late IndoorNavigationCubit navigation;
  late VoiceGuidanceService voice;
  late StreamController<bool> saved;
  late Future<bool> Function() load;
  late PublishedRoute way;

  IndoorNavigationState at(
    int node, {
    GuidanceMode mode = GuidanceMode.map,
    bool calibrated = false,
    LocationQuality quality = LocationQuality.located,
    bool invalid = false,
    bool recalculating = false,
    IndoorPosition? where,
    PublishedRoute? on,
    String session = 's1',
  }) => IndoorNavigationState(
    sessionId: session,
    target: target,
    quality: quality,
    position: where ?? position(),
    route: on ?? way,
    progress: RouteProgress(node, node, node / 4, false),
    mode: mode,
    routeInvalid: invalid,
    recalculating: recalculating,
    spatialReferenceReady: calibrated,
  );
  Future<void> show(IndoorNavigationState state) async {
    navigation.emit(state);
    await pumpEventQueue();
  }

  Future<void> begin() async {
    await show(const IndoorNavigationState(sessionId: 's1', target: target));
    await show(at(0));
  }

  /// The instruction being spoken ends and the list starts again.
  void next() {
    engine.end();
    engine.spoken.clear();
  }

  VoiceGuidanceService create() => VoiceGuidanceService(
    engine,
    reader,
    loadPreference: () => load(),
    preferenceChanges: saved.stream,
    siteMaps: maps,
    arTurnDelay: const Duration(milliseconds: 20),
    speechLimit: const Duration(milliseconds: 60),
  )..attach(navigation);

  setUp(() {
    engine = FakeEngine();
    reader = FakeReader();
    maps = FakeMaps();
    saved = StreamController<bool>.broadcast(sync: true);
    load = () async => true;
    way = route();
    navigation = IndoorNavigationCubit(
      Repository(),
      Scan(),
      clock: () => position().observedAt,
    );
    voice = create();
    addTearDown(() async {
      await voice.close();
      await navigation.close();
    });
  });

  group('milestones', () {
    test('the whole trip is said once', () async {
      await begin();
      expect(engine.spoken, ['Comienza tu recorrido hacia Rayos X.']);
      next();
      await show(at(0));
      expect(engine.spoken, isEmpty);

      for (final (node, text) in [
        (1, 'Gira a la derecha.'),
        (2, 'Toma las escaleras hacia Segundo piso.'),
        (3, 'Llegaste a Segundo piso. Continúa por la ruta indicada.'),
        (4, 'Llegaste a Rayos X.'),
      ]) {
        await show(at(node));
        await show(at(node));
        expect(engine.spoken, [text]);
        next();
      }
    });

    test('a node left behind is not announced', () async {
      await begin();
      next();
      await show(at(2));
      next();
      await show(at(1));
      expect(engine.spoken, isEmpty);
    });

    test('without the map floors have no name', () async {
      maps.failing = true;
      await begin();
      next();
      await show(at(2));
      expect(engine.spoken, ['Toma las escaleras hacia el siguiente piso.']);
    });

    test('a deviation and its new route', () async {
      await begin();
      next();
      await show(at(0, invalid: true));
      expect(engine.spoken, [
        'Te desviaste de la ruta. Espera la nueva indicación.',
      ]);
      next();
      await show(at(0, invalid: true, recalculating: true));
      expect(engine.spoken, isEmpty);
      await show(at(1, on: route()));
      expect(engine.spoken, ['Ruta actualizada. Gira a la derecha.']);
    });

    test('a requested recalculation', () async {
      await begin();
      next();
      await show(at(0, invalid: true, recalculating: true));
      expect(engine.spoken, ['Calculando una nueva ruta.']);
    });

    test('a map that changed', () async {
      await begin();
      next();
      await show(at(0, invalid: true, where: position('v2')));
      expect(engine.spoken, ['El mapa cambió. Espera la nueva ruta.']);
    });

    test('a route that could not be calculated', () async {
      await begin();
      next();
      await show(at(0, invalid: true, recalculating: true));
      next();
      await show(at(0, invalid: true));
      expect(engine.spoken, [
        'No se pudo calcular la ruta. Revisa la pantalla.',
      ]);
    });

    test('the signal lost and recovered, once each', () async {
      await begin();
      next();
      await show(at(0, quality: LocationQuality.signalLost));
      await show(at(0, quality: LocationQuality.error));
      expect(engine.spoken, ['Se perdió tu ubicación. Detente un momento.']);
      next();
      await show(at(0));
      expect(engine.spoken, ['Ubicación recuperada.']);
    });

    test('a position that never existed is not lost', () async {
      await show(
        const IndoorNavigationState(
          sessionId: 's1',
          target: target,
          quality: LocationQuality.error,
        ),
      );
      expect(voice.state.instruction, isNull);
    });

    test('AR that stops', () async {
      await begin();
      await show(at(0, mode: GuidanceMode.ar));
      next();
      await show(at(0, mode: GuidanceMode.fallback));
      expect(engine.spoken, [
        'La guía con cámara se detuvo. Continúa en el mapa.',
      ]);
    });

    test('arriving in AR does not say that AR stopped', () async {
      await begin();
      await show(at(3, mode: GuidanceMode.ar));
      next();
      await show(at(4, mode: GuidanceMode.ar));
      await show(at(4, mode: GuidanceMode.fallback));
      expect(engine.spoken, ['Llegaste a Rayos X.']);
    });
  });

  group('AR turns', () {
    Future<void> wait() => Future.delayed(const Duration(milliseconds: 40));
    setUp(() async {
      await begin();
      await show(at(0, mode: GuidanceMode.ar, calibrated: true));
      next();
    });

    test('a turn that lasts is said once', () async {
      voice.onArTurn(RouteTurn.left);
      voice.onArTurn(RouteTurn.left);
      await wait();
      voice.onArTurn(RouteTurn.left);
      await wait();
      expect(engine.spoken, ['Gira a la izquierda.']);
    });

    test('a movement of the phone is not a turn', () async {
      voice.onArTurn(RouteTurn.right);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      voice.onArTurn(RouteTurn.straight);
      await wait();
      expect(engine.spoken, isEmpty);
    });

    test('the turn of the plan is left to the camera', () async {
      await show(at(1, mode: GuidanceMode.ar, calibrated: true));
      expect(engine.spoken, isEmpty);
    });

    test('before calibrating the plan still says it', () async {
      await show(at(1, mode: GuidanceMode.ar));
      expect(engine.spoken, ['Gira a la derecha.']);
    });

    test('a turn pending when leaving AR is dropped', () async {
      voice.onArTurn(RouteTurn.around);
      await show(at(0, mode: GuidanceMode.map));
      await wait();
      expect(engine.spoken, isEmpty);
    });

    test(
      'pausing tracking drops a turn and lets it be detected again',
      () async {
        voice.onArTurn(RouteTurn.left);
        voice.pauseArTurns();
        await wait();
        expect(engine.spoken, isEmpty);
        voice.onArTurn(RouteTurn.left);
        await wait();
        expect(engine.spoken, ['Gira a la izquierda.']);
      },
    );
  });

  test('the coordinator passes the turn of Unity and keeps the HUD', () async {
    final turns = <RouteTurn>[];
    var pauses = 0;
    final bridge = _ArBridge();
    final coordinator = NavigationArCoordinator(
      navigation,
      bridge,
      onTurn: turns.add,
      onTrackingPaused: () => pauses++,
    );
    addTearDown(coordinator.dispose);
    await show(
      IndoorNavigationState(
        sessionId: 's1',
        target: target,
        quality: LocationQuality.located,
        position: position(),
        route: way,
        progress: const RouteProgress(0, 0, 0, false),
      ),
    );
    await coordinator.open();
    bridge.controller.add({
      'state': 'navigation_ready',
      'reason': 'android_host',
    });
    await pumpEventQueue();
    bridge.controller.add({
      'state': 'route_accepted',
      'reason': 'sessionId=s1-ar-1',
    });
    bridge.controller.add({'state': 'normal'});
    bridge.controller.add({
      'state': 'calibration_accepted',
      'reason': 'sessionId=s1-ar-1',
    });
    await pumpEventQueue();
    for (final turn in ['left', 'right', 'around', 'straight', 'x']) {
      bridge.controller.add({
        'state': 'guidance',
        'reason': 'sessionId=s1-ar-1;turn=$turn;meters=3',
      });
      await pumpEventQueue();
    }
    expect(turns, [
      RouteTurn.left,
      RouteTurn.right,
      RouteTurn.around,
      RouteTurn.straight,
      RouteTurn.straight,
    ]);
    bridge.controller.add({'state': 'limited'});
    await pumpEventQueue();
    expect(pauses, 1);
  });

  group('playback', () {
    test('a more urgent instruction interrupts', () async {
      await begin();
      await show(at(0, invalid: true));
      expect(engine.spoken, hasLength(2));
    });

    test('a less urgent one waits for its turn', () async {
      await begin();
      next();
      await show(at(0, quality: LocationQuality.signalLost));
      await show(at(1));
      // Recovered, then the turn: the last one is what is still useful.
      expect(engine.spoken, ['Se perdió tu ubicación. Detente un momento.']);
      engine.end();
      expect(engine.spoken.last, 'Gira a la derecha.');
      expect(engine.spoken, hasLength(2));
    });

    test('what waited is dropped if the route is no longer valid', () async {
      await begin();
      next();
      await show(at(0, quality: LocationQuality.signalLost));
      await show(at(1));
      await show(at(1, invalid: true));
      engine.end();
      expect(engine.spoken, isNot(contains('Gira a la derecha.')));
    });

    test('the end of a replaced instruction does not end the new', () async {
      await begin();
      final replaced = engine.id!;
      await show(at(0, quality: LocationQuality.signalLost));
      await show(at(1));
      engine.controller.add(SpeechEvent(replaced, SpeechResult.done));
      expect(engine.spoken.last, 'Se perdió tu ubicación. Detente un momento.');
      engine.end();
      expect(engine.spoken.last, 'Gira a la derecha.');
    });

    test('a call drops the instruction and what waited', () async {
      await begin();
      next();
      await show(at(0, quality: LocationQuality.signalLost));
      await show(at(1));
      engine.end(SpeechResult.interrupted);
      expect(engine.spoken, hasLength(1));
      await show(at(2));
      expect(engine.spoken.last, startsWith('Toma las escaleras'));
    });

    test('an engine that never ends does not block the next', () async {
      await begin();
      await show(at(0, quality: LocationQuality.signalLost));
      await show(at(1));
      await Future.delayed(const Duration(milliseconds: 100));
      expect(engine.spoken.last, 'Gira a la derecha.');
    });

    test('stopping the trip is silence', () async {
      await begin();
      await show(const IndoorNavigationState());
      expect(engine.stops, 1);
      expect(voice.state.instruction, isNull);
    });

    test('a new destination starts again', () async {
      await begin();
      way = route();
      await show(const IndoorNavigationState(sessionId: 's2', target: target));
      expect(engine.stops, 1);
      engine.spoken.clear();
      await show(at(0, session: 's2'));
      expect(engine.spoken, ['Comienza tu recorrido hacia Rayos X.']);
    });
  });

  group('preference', () {
    test('off by default: nothing is spoken nor prepared', () async {
      load = () async => false;
      await begin();
      await show(at(1));
      expect(engine.spoken, isEmpty);
      expect(engine.prepared, 0);
    });

    test('if it cannot be read it is off and can be turned on', () async {
      load = () async => throw StateError('offline');
      await begin();
      expect(engine.spoken, isEmpty);
      expect(voice.state.preferenceFailed, isTrue);

      voice.toggle();
      await pumpEventQueue();
      expect(engine.spoken, ['Comienza tu recorrido hacia Rayos X.']);
    });

    test('muting silences and resuming says where the visitor is', () async {
      await begin();
      voice.toggle();
      expect(engine.stops, 1);
      engine.spoken.clear();
      await show(at(1));
      expect(engine.spoken, isEmpty);
      voice.toggle();
      await pumpEventQueue();
      expect(engine.spoken, ['Gira a la derecha.']);
    });

    test('a change in the profile applies at once', () async {
      await begin();
      saved.add(false);
      expect(engine.stops, 1);
      engine.spoken.clear();
      await show(at(1));
      saved.add(true);
      await pumpEventQueue();
      expect(engine.spoken, ['Gira a la derecha.']);
    });

    test('a change made while it is read is the one that counts', () async {
      final slow = Completer<bool>();
      load = () => slow.future;
      await begin();
      saved.add(false);
      slow.complete(true);
      await pumpEventQueue();
      expect(voice.state.enabled, isFalse);
    });

    test('an answer for a previous trip is ignored', () async {
      final slow = Completer<bool>();
      load = () => slow.future;
      await begin();
      load = () async => false;
      await show(const IndoorNavigationState(sessionId: 's2', target: target));
      slow.complete(true);
      await pumpEventQueue();
      expect(voice.state.enabled, isFalse);
    });

    test('what was chosen lasts one trip', () async {
      await begin();
      voice.toggle();
      await show(const IndoorNavigationState(sessionId: 's2', target: target));
      expect(voice.state.enabled, isTrue);
    });

    test('the profile only notifies what it saved', () async {
      var status = 200;
      final profiles = ProfileRepository(
        MockClient(
          (request) async => http.Response(
            '{"avoidStairs":false,"simplerRoute":false,"voiceGuidance":true,"configured":true}',
            status,
          ),
        ),
        ApiConfiguration(baseUrl: Uri.parse('https://example.test')),
      );
      final changes = <bool>[];
      profiles.savedPreferences.listen((p) => changes.add(p.voiceGuidance));
      await profiles.preferences();
      await pumpEventQueue();
      expect(changes, isEmpty);
      await profiles.savePreferences(
        const RoutePreferences(voiceGuidance: true),
      );
      await pumpEventQueue();
      expect(changes, [true]);
      status = 500;
      await expectLater(
        profiles.savePreferences(const RoutePreferences()),
        throwsStateError,
      );
      await pumpEventQueue();
      expect(changes, [true]);
    });
  });

  group('screen reader', () {
    test('the voice is silent and the instruction stays on screen', () async {
      reader.active = true;
      await voice.close();
      voice = create();
      await begin();
      await show(at(1));
      expect(engine.spoken, isEmpty);
      expect(engine.prepared, 0);
      expect(voice.state.instruction, 'Gira a la derecha.');
    });

    test('turning it on in the middle silences the voice', () async {
      await begin();
      reader.set(true);
      expect(engine.stops, 1);
      engine.spoken.clear();
      await show(at(1));
      expect(engine.spoken, isEmpty);
      reader.set(false);
      await pumpEventQueue();
      expect(engine.spoken, ['Gira a la derecha.']);
    });
  });

  group('engine', () {
    for (final problem in [
      SpeechAvailability.noEngine,
      SpeechAvailability.noLanguage,
    ]) {
      test('$problem does not affect the trip and can be retried', () async {
        engine.availability = problem;
        await begin();
        await show(at(1));
        expect(engine.spoken, isEmpty);
        expect(engine.prepared, 1);
        expect(voice.state.availability, problem);

        engine.availability = SpeechAvailability.ready;
        await voice.retry();
        expect(engine.spoken, ['Gira a la derecha.']);
      });

      test('$problem is looked for again on the next trip', () async {
        engine.availability = problem;
        await begin();
        engine.availability = SpeechAvailability.ready;
        await show(
          const IndoorNavigationState(sessionId: 's2', target: target),
        );
        expect(voice.state.availability, SpeechAvailability.ready);
      });
    }

    test('a failure in the middle stops the voice, not the trip', () async {
      await begin();
      engine.failing = true;
      await show(at(1));
      expect(voice.state.availability, SpeechAvailability.failed);
      engine.failing = false;
      engine.spoken.clear();
      await show(at(2));
      expect(engine.spoken, isEmpty);
      await voice.retry();
      expect(engine.spoken, ['Toma las escaleras hacia Segundo piso.']);
    });

    test('an error while speaking is a failure', () async {
      await begin();
      engine.end(SpeechResult.error);
      expect(voice.state.availability, SpeechAvailability.failed);
    });
  });

  group('android channel', () {
    const channel = MethodChannel('com.uitopic.rumbo/tts');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    late List<MethodCall> calls;
    Object? Function(MethodCall call)? answer;
    setUp(() {
      calls = [];
      answer = (_) => 'ready';
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return answer!(call);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    test('speaks with an id and reports how it ended', () async {
      final tts = AndroidSpeechEngine();
      expect(await tts.prepare(), SpeechAvailability.ready);
      await tts.speak('7', 'Hola');
      await tts.stop();
      expect(calls.map((call) => call.method), ['prepare', 'speak', 'stop']);
      expect(calls[1].arguments, {'id': '7', 'text': 'Hola'});

      final ended = tts.events.take(3).toList();
      for (final arguments in [
        {'id': '7', 'type': 'done'},
        {'id': '8', 'type': 'unknown'},
        'x',
        {'id': '8', 'type': 'interrupted'},
        {'id': '9', 'type': 'error'},
      ]) {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('event', arguments)),
          (_) {},
        );
      }
      expect((await ended).map((event) => (event.id, event.result)), [
        ('7', SpeechResult.done),
        ('8', SpeechResult.interrupted),
        ('9', SpeechResult.error),
      ]);
    });

    for (final (value, availability) in [
      ('noEngine', SpeechAvailability.noEngine),
      ('noLanguage', SpeechAvailability.noLanguage),
      ('other', SpeechAvailability.failed),
      (null, SpeechAvailability.failed),
    ]) {
      test('$value is $availability', () async {
        answer = (_) => value;
        expect(await AndroidSpeechEngine().prepare(), availability);
      });
    }

    test('without the native side there is no engine', () async {
      messenger.setMockMethodCallHandler(channel, null);
      expect(
        await AndroidSpeechEngine().prepare(),
        SpeechAvailability.noEngine,
      );
    });

    test('an engine that never answers counts as absent', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) => Completer<Object?>().future,
      );
      final tts = AndroidSpeechEngine(timeout: const Duration(milliseconds: 5));
      expect(await tts.prepare(), SpeechAvailability.noEngine);
    });
  });

  group('android screen reader', () {
    const channel = MethodChannel('com.uitopic.rumbo/screen_reader');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    void answer(Future<Object?> Function() value) {
      messenger.setMockMethodCallHandler(channel, (_) => value());
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    Future<void> change(bool value) => messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('changed', value)),
      (_) {},
    );

    test('is known from the start', () async {
      answer(() async => true);
      final talkBack = AndroidScreenReader();
      expect(await talkBack.changes.first, isTrue);
      expect(talkBack.active, isTrue);
    });

    test('follows its changes, without repeating them', () async {
      answer(() async => false);
      final talkBack = AndroidScreenReader();
      final changes = <bool>[];
      talkBack.changes.listen(changes.add);
      await pumpEventQueue();
      for (final value in [true, true, false]) {
        await change(value);
      }
      await pumpEventQueue();
      expect(changes, [true, false]);
    });

    test('a change that arrives before the first answer counts', () async {
      final slow = Completer<bool>();
      answer(() => slow.future);
      final talkBack = AndroidScreenReader();
      await change(true);
      slow.complete(false);
      await pumpEventQueue();
      expect(talkBack.active, isTrue);
    });

    test('without the native side it is off', () async {
      final talkBack = AndroidScreenReader();
      await pumpEventQueue();
      expect(talkBack.active, isFalse);
    });
  });

  group('panel', () {
    Future<void> open(WidgetTester tester, VoiceGuidanceState state) async {
      voice.emit(state);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VoiceGuidancePanel(voice: voice)),
        ),
      );
    }

    testWidgets('mutes and resumes', (tester) async {
      await open(
        tester,
        const VoiceGuidanceState(
          preference: true,
          availability: SpeechAvailability.ready,
        ),
      );
      await tester.tap(find.text('Silenciar voz'));
      await tester.pump();
      expect(find.text('Activar voz'), findsOneWidget);
      expect(voice.state.enabled, isFalse);
    });

    testWidgets('explains a preference that could not be read', (tester) async {
      await open(tester, const VoiceGuidanceState(preferenceFailed: true));
      expect(find.textContaining('No se pudo leer'), findsOneWidget);
      expect(find.text('Activar voz'), findsOneWidget);
    });

    for (final (availability, text) in [
      (SpeechAvailability.noEngine, 'no tiene un motor de voz'),
      (SpeechAvailability.noLanguage, 'No hay una voz en español'),
      (SpeechAvailability.failed, 'dejó de responder'),
    ]) {
      testWidgets('explains $availability', (tester) async {
        await open(
          tester,
          VoiceGuidanceState(preference: true, availability: availability),
        );
        expect(find.textContaining(text), findsOneWidget);
        expect(find.text('Reintentar voz'), findsOneWidget);
      });
    }

    testWidgets('problems are not shown to who does not use it', (
      tester,
    ) async {
      await open(
        tester,
        const VoiceGuidanceState(
          preference: false,
          availability: SpeechAvailability.noEngine,
        ),
      );
      expect(find.textContaining('motor de voz'), findsNothing);
    });

    testWidgets('is hidden where there is no voice', (tester) async {
      await open(
        tester,
        const VoiceGuidanceState(availability: SpeechAvailability.unsupported),
      );
      expect(find.byType(OutlinedButton), findsNothing);
    });

    testWidgets('TalkBack can announce the instruction', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(
        tester,
        const VoiceGuidanceState(
          preference: true,
          screenReader: true,
          instruction: 'Gira a la derecha.',
        ),
      );
      expect(
        tester.getSemantics(find.text('Gira a la derecha.')),
        matchesSemantics(label: 'Gira a la derecha.', isLiveRegion: true),
      );
      semantics.dispose();
    });
  });

  test('the app connects the voice to the navigation', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    addTearDown(serviceLocator.reset);
    await setupDependencies();
    serviceLocator.allowReassignment = true;
    serviceLocator.registerSingleton<SpeechEngine>(engine);
    serviceLocator.registerSingleton<ScreenReader>(reader);
    serviceLocator.registerSingleton<SiteMapRepository>(maps);
    serviceLocator.registerSingleton<ProfileRepository>(
      ProfileRepository(
        MockClient(
          (_) async => http.Response(
            '{"avoidStairs":false,"simplerRoute":false,"voiceGuidance":true,"configured":true}',
            200,
          ),
        ),
        ApiConfiguration(baseUrl: Uri.parse('https://example.test')),
      ),
    );
    serviceLocator<IndoorNavigationCubit>()
      ..emit(const IndoorNavigationState(sessionId: 's1', target: target))
      ..emit(at(0));
    await pumpEventQueue();
    expect(engine.spoken, ['Comienza tu recorrido hacia Rayos X.']);
  });
}
