import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rumbo_mobile_application/analytics/application/feedback_outbox.dart';
import 'package:rumbo_mobile_application/analytics/domain/feedback.dart';
import 'package:rumbo_mobile_application/iam/domain/session.dart';
import 'package:rumbo_mobile_application/shared/domain/uuid.dart';

import 'feedback_fixtures.dart';

void main() {
  late Device device;
  setUp(() => device = Device());

  test('ids are distinct version 4 UUIDs', () {
    final ids = List.generate(200, (_) => newUuid());
    expect(ids.toSet(), hasLength(200));
    final pattern = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    expect(ids, everyElement(matches(pattern)));
  });

  group('contract', () {
    test('a trip sends its start and finish without the visitor', () async {
      await device.outbox.record('ana', trip());

      expect(device.api.calls.single.$1, 'navigation-events');
      expect(device.api.calls.single.$2, {
        'events': [
          {
            'navigationSessionId': 's1',
            'siteId': 'site',
            'eventType': 'NAVIGATION_STARTED',
            'occurredAt': '2026-12-01T15:00:00.000Z',
            'metadata': {'destinationNodeReference': 'b'},
          },
          {
            'navigationSessionId': 's1',
            'siteId': 'site',
            'eventType': 'NAVIGATION_FINISHED',
            'occurredAt': '2026-12-01T15:01:30.000Z',
            'metadata': {'result': 'ARRIVED', 'durationSeconds': 90},
          },
        ],
      });
      expect(device.storage.values, isEmpty);
    });

    test('a rating carries its session and destination', () async {
      await device.outbox.submit(
        FeedbackSubmission.rating(
          id: 'r1',
          session: trip(),
          score: 4,
          comment: '  Muy\u0000 claro ',
        ),
      );
      expect(device.api.bodies('navigation-ratings').single, {
        'id': 'r1',
        'navigationSessionId': 's1',
        'siteId': 'site',
        'destinationNodeReference': 'b',
        'score': 4,
        'comment': 'Muy claro',
      });
    });

    test('a report only carries what it has', () async {
      await device.outbox.submit(incident());
      await device.outbox.submit(incident(id: 'i2', at: null));
      expect(device.api.bodies('incident-reports'), [
        {
          'id': 'i1',
          'siteId': 'site',
          'category': 'BLOCKED_PATH',
          'floorId': 'f',
          'nodeReference': 'a',
          'x': 3.0,
          'y': 4.0,
        },
        {'id': 'i2', 'siteId': 'site', 'category': 'BLOCKED_PATH'},
      ]);
    });
  });

  group('delivery', () {
    test('the events of the trip go before its feedback', () async {
      device.api.offline();
      await device.outbox.record('ana', trip());
      expect(
        await device.outbox.submit(rating()),
        FeedbackOutcome.pending,
      );
      device.api
        ..online()
        ..calls.clear();

      await device.outbox.flush();

      expect(device.api.paths, ['navigation-events', 'navigation-ratings']);
      expect(device.storage.values, isEmpty);
    });

    test('a pending one survives a restart with the same id', () async {
      device.api.offline();
      await device.outbox.submit(rating());
      final first = device.api.bodies('navigation-ratings').single;
      device.api
        ..online()
        ..calls.clear();

      await device.open().flush();

      expect(device.api.bodies('navigation-ratings').single, first);
      expect(device.outbox.items, isEmpty);
    });

    test('a lost answer is sent again with the same body', () async {
      device.api.answer = (_, _) => Completer<http.Response>().future;
      expect(await device.outbox.submit(incident()), FeedbackOutcome.pending);
      device.api.online();
      await device.outbox.flush();

      final sent = device.api.bodies('incident-reports');
      expect(sent, hasLength(2));
      expect(sent.first, sent.last);
    });

    for (final status in [401, 408, 429, 500, 503]) {
      test('$status keeps the feedback pending', () async {
        device.api.fail('incident-reports', status);
        expect(await device.outbox.submit(incident()), FeedbackOutcome.pending);
        expect(device.outbox.items.single.status, FeedbackStatus.pending);
      });
    }

    test('an expired session keeps it pending', () async {
      device.api.answer = (_, _) async => throw const SessionFailure('expiró');
      expect(await device.outbox.submit(incident()), FeedbackOutcome.pending);
      expect(device.outbox.items, hasLength(1));
    });

    test('one the API cannot take now does not hold the others', () async {
      device.api.fail('incident-reports', 500);
      await device.outbox.submit(incident());
      expect(await device.outbox.submit(rating()), FeedbackOutcome.sent);
      expect(device.outbox.items.single.id, 'i1');
    });

    for (final (status, code) in [
      (400, 'VALIDATION_FAILED'),
      (403, 'FORBIDDEN'),
      (409, 'FEEDBACK_CONFLICT'),
    ]) {
      test('$code is rejected and not retried', () async {
        device.api.fail('incident-reports', status, code);
        expect(
          await device.outbox.submit(incident()),
          FeedbackOutcome.rejected,
        );
        await device.outbox.flush();
        expect(device.api.bodies('incident-reports'), hasLength(1));

        await device.outbox.discard('i1');
        expect(device.outbox.items, isEmpty);
      });
    }

    test('a pending one cannot be discarded', () async {
      device.api.offline();
      await device.outbox.submit(incident());
      await device.outbox.discard('i1');
      expect(device.outbox.items, hasLength(1));
    });

    test('an already rated session leaves the outbox', () async {
      device.api.fail('navigation-ratings', 409, 'SESSION_ALREADY_RATED');
      expect(
        await device.outbox.submit(rating()),
        FeedbackOutcome.alreadyRated,
      );
      expect(device.outbox.items, isEmpty);
      expect(device.outbox.rated('s1'), isTrue);
    });

    test('an unknown session sends its events once more', () async {
      var known = false;
      device.api.answer = (path, _) async {
        if (path == 'navigation-events') known = true;
        return http.Response(
          '{"code":"SESSION_NOT_FINISHED"}',
          path == 'navigation-ratings' && !known ? 409 : 201,
        );
      };
      expect(await device.outbox.submit(rating()), FeedbackOutcome.sent);
      expect(device.api.paths, [
        'navigation-ratings',
        'navigation-events',
        'navigation-ratings',
      ]);
    });

    test('a session that stays unknown is rejected without looping', () async {
      device.api.fail('navigation-ratings', 409, 'SESSION_NOT_FINISHED');
      expect(await device.outbox.submit(rating()), FeedbackOutcome.rejected);
      expect(device.api.calls, hasLength(3));
    });

    test('losing the network while resending the events keeps it', () async {
      device.api.answer = (path, _) async => path == 'navigation-events'
          ? throw http.ClientException('off')
          : http.Response('{"code":"SESSION_NOT_FINISHED"}', 409);
      expect(await device.outbox.submit(rating()), FeedbackOutcome.pending);
    });

    test('a location out of the map can be sent without it', () async {
      device.api.fail('incident-reports', 422, 'INVALID_FEEDBACK_LOCATION');
      expect(
        await device.outbox.submit(incident()),
        FeedbackOutcome.invalidLocation,
      );
      device.api.online();

      expect(
        await device.outbox.sendWithoutLocation('i1'),
        FeedbackOutcome.sent,
      );
      expect(device.api.bodies('incident-reports').last, {
        'id': 'i1',
        'siteId': 'site',
        'category': 'BLOCKED_PATH',
      });
    });

    test('without a location to remove it is rejected', () async {
      device.api.fail('incident-reports', 422, 'INVALID_FEEDBACK_LOCATION');
      expect(
        await device.outbox.submit(incident(at: null)),
        FeedbackOutcome.rejected,
      );
    });

    test('a trip the API does not accept is dropped', () async {
      device.api.fail('navigation-events', 400, 'VALIDATION_FAILED');
      await device.outbox.record('ana', trip());
      expect(device.storage.values, isEmpty);
    });

    test('a trip that finishes while its start is sent keeps its finish', () async {
      final answer = Completer<http.Response>();
      device.api.answer = (_, body) async =>
          (body['events'] as List).length == 1
          ? await answer.future
          : http.Response('{}', 202);
      final started = device.outbox.record('ana', trip(finished: false));
      await pumpEventQueue();
      final finished = device.outbox.record('ana', trip());
      await pumpEventQueue();
      answer.complete(http.Response('{}', 202));
      await Future.wait([started, finished]);

      expect(
        (device.api.bodies('navigation-events').last['events'] as List).last,
        containsPair('eventType', 'NAVIGATION_FINISHED'),
      );
      expect(device.storage.values, isEmpty);
    });
  });

  group('duplicates and limits', () {
    test('a session is rated once', () async {
      device.api.offline();
      await device.outbox.submit(rating());
      expect(
        await device.outbox.submit(rating(id: 'r2')),
        FeedbackOutcome.pending,
      );
      expect(device.outbox.rated('s1'), isFalse);
      device.api.online();
      await device.outbox.flush();
      expect(
        await device.outbox.submit(rating(id: 'r3')),
        FeedbackOutcome.alreadyRated,
      );
      expect(
        device.api.bodies('navigation-ratings').map((body) => body['id']),
        everyElement('r1'),
      );
    });

    test('simultaneous deliveries send each one once', () async {
      device.api.offline();
      await device.outbox.submit(incident());
      device.api
        ..online()
        ..calls.clear();
      await Future.wait([device.outbox.flush(), device.outbox.flush()]);
      expect(device.api.calls, hasLength(1));
    });

    test('a full outbox refuses without dropping anything', () async {
      device.api.offline();
      for (var i = 0; i < FeedbackOutbox.maxFeedback; i++) {
        await device.outbox.submit(incident(id: '$i'));
      }
      expect(
        await device.outbox.submit(incident(id: 'extra')),
        FeedbackOutcome.full,
      );
      expect(device.outbox.items, hasLength(FeedbackOutbox.maxFeedback));
      expect(device.outbox.items.first.id, '0');
    });

    test('a device that cannot store it sends nothing', () async {
      device.storage.failing = true;
      expect(
        await device.outbox.submit(incident()),
        FeedbackOutcome.notStored,
      );
      expect(device.api.calls, isEmpty);
      device.storage.failing = false;
      expect(await device.outbox.submit(incident()), FeedbackOutcome.sent);
    });

    test('an unreadable outbox is set aside', () async {
      device.storage.values['rumbo.visitor.feedback.ana'] = '{broken';
      expect(await device.outbox.submit(incident()), FeedbackOutcome.sent);
      expect(
        device.storage.values['rumbo.visitor.feedback.ana.unreadable'],
        '{broken',
      );
    });
  });

  group('accounts', () {
    test('what is pending waits for its own account', () async {
      device.api.offline();
      await device.outbox.submit(incident());
      device.api
        ..online()
        ..calls.clear();

      device.account = null;
      await device.outbox.flush();
      expect(device.outbox.items, isEmpty);
      device.account = 'luis';
      await device.outbox.flush();
      expect(device.outbox.items, isEmpty);
      expect(device.api.calls, isEmpty);

      device.account = 'ana';
      await device.outbox.flush();
      expect(device.api.bodies('incident-reports').single['id'], 'i1');
    });

    test('changing the account in the middle stops the delivery', () async {
      device.api.offline();
      await device.outbox.submit(incident());
      await device.outbox.submit(incident(id: 'i2'));
      device.api
        ..calls.clear()
        ..answer = (_, _) async {
          device.account = 'luis';
          return http.Response('{}', 201);
        };
      await device.outbox.flush();
      expect(device.api.calls, hasLength(1));
    });

    test('the trip of an account that left is kept for it', () async {
      device.account = null;
      await device.outbox.record('ana', trip());
      expect(device.api.calls, isEmpty);
      device.account = 'ana';
      await device.outbox.flush();
      expect(device.api.paths, ['navigation-events']);
    });

    test('nothing is submitted without a session', () async {
      device.account = null;
      expect(
        await device.outbox.submit(incident()),
        FeedbackOutcome.notStored,
      );
      expect(device.storage.values, isEmpty);
    });
  });
}
