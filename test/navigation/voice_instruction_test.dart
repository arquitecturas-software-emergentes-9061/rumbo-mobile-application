import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/voice_instruction_service.dart';

RouteNode node(String id, double x, double y, [String floor = '1']) =>
    RouteNode(id, floor, 'p$floor', x, y);

PublishedRoute path(List<RouteNode> nodes, [List<String?> kinds = const []]) =>
    PublishedRoute(
      siteId: 'site',
      modelVersionId: 'v',
      nodes: nodes,
      legKinds: kinds,
    );

void main() {
  const service = VoiceInstructionService();
  String? names(String floor, String plan) => 'Piso $floor';
  String? noNames(String floor, String plan) => null;

  /// Walks east to (10, 0) and leaves towards [x], [y]; it does not end there.
  PublishedRoute corner(double x, double y) => path([
    node('a', 0, 0),
    node('b', 10, 0),
    node('c', x, y),
    node('d', x + (x - 10), y + y),
  ]);

  group('turns, with the y axis of the plan downwards', () {
    for (final (name, x, y, turn) in [
      ('east then south', 10.0, 10.0, RouteTurn.right),
      ('east then north', 10.0, -10.0, RouteTurn.left),
      ('east then east', 20.0, 0.0, RouteTurn.straight),
      ('east then west', 0.0, 0.0, RouteTurn.around),
      ('a slight bend', 20.0, 5.0, RouteTurn.straight),
      ('just over the threshold', 20.0, 5.6, RouteTurn.right),
      ('almost back', 0.0, 6.0, RouteTurn.around),
    ]) {
      test('$name is $turn', () {
        expect(service.turnAt(corner(x, y), 1), turn);
      });
    }

    test('legs without length do not hide the turn', () {
      final route = path([
        node('a', 0, 0),
        node('b', 10, 0),
        node('b2', 10, 0),
        node('c', 10, 10),
      ]);
      expect(service.turnAt(route, 1), RouteTurn.right);
    });

    test('there is no turn at the ends nor across floors', () {
      expect(service.turnAt(corner(10, 10), 0), RouteTurn.straight);
      expect(service.turnAt(corner(10, 10), 3), RouteTurn.straight);
      final across = path([
        node('a', 0, 0),
        node('b', 10, 0, '2'),
        node('c', 10, 10, '2'),
      ]);
      expect(service.turnAt(across, 1), RouteTurn.straight);
    });
  });

  group('sentences', () {
    String? at(PublishedRoute route, int index, {bool turns = true}) =>
        service.atNode(route, index, names, turns: turns)?.text;

    test('a turn', () {
      expect(at(corner(10, 10), 1), 'Gira a la derecha.');
      expect(at(corner(10, -10), 1), 'Gira a la izquierda.');
      expect(at(corner(0, 0), 1), 'Da media vuelta.');
    });

    test('going straight says nothing', () {
      expect(at(corner(20, 0), 1), isNull);
      expect(at(corner(20, 0), 0), isNull);
    });

    test('a turn in AR is left to the camera', () {
      expect(at(corner(10, 10), 1, turns: false), isNull);
    });

    test('the last leg announces the destination', () {
      final nodes = [node('a', 0, 0), node('b', 10, 0), node('c', 10, 10)];
      expect(at(path(nodes), 1), 'Gira a la derecha. Tu destino está cerca.');
      final straight = [node('a', 0, 0), node('b', 10, 0), node('c', 20, 0)];
      expect(
        at(path(straight), 1),
        'Continúa recto. Tu destino está cerca.',
      );
      expect(at(path(straight), 2), isNull);
      expect(at(path(straight), 9), isNull);
      expect(at(path(straight), -1), isNull);
    });

    test('a door', () {
      final nodes = [
        node('a', 0, 0),
        node('b', 10, 0),
        node('c', 10, 10),
        node('d', 10, 20),
      ];
      expect(
        at(path(nodes, ['CORRIDOR', 'DOORWAY', 'CORRIDOR']), 1),
        'Gira a la derecha y pasa por la puerta.',
      );
      expect(
        at(path(nodes, ['DOORWAY', 'CORRIDOR', 'CORRIDOR']), 0),
        'Pasa por la puerta.',
      );
    });

    for (final (kind, text) in [
      ('ELEVATOR', 'Toma el ascensor hacia Piso 2.'),
      ('STAIRS', 'Toma las escaleras hacia Piso 2.'),
      ('RAMP', 'Toma la rampa hacia Piso 2.'),
      (null, 'Cambia de piso hacia Piso 2.'),
    ]) {
      test('$kind changes the floor', () {
        final route = path([node('a', 0, 0), node('b', 0, 0, '2')], [kind]);
        final instruction = service.atNode(route, 0, names)!;
        expect(instruction.text, text);
        expect(instruction.priority, VoicePriority.floorChange);
      });
    }

    test('floors without a name or with only a number', () {
      final route = path(
        [node('a', 0, 0), node('b', 0, 0, '2'), node('c', 5, 0, '2')],
        ['STAIRS', 'CORRIDOR'],
      );
      expect(
        service.atNode(route, 0, noNames)!.text,
        'Toma las escaleras hacia el siguiente piso.',
      );
      expect(
        service.atNode(route, 1, noNames)!.text,
        'Llegaste al piso indicado. Continúa por la ruta indicada.',
      );
      expect(
        service.atNode(route, 0, (_, _) => ' 2 ')!.text,
        'Toma las escaleras hacia piso 2.',
      );
    });

    test('the new floor is confirmed, even to change again', () {
      final route = path(
        [node('a', 0, 0), node('b', 0, 0, '2'), node('c', 0, 0, '3')],
        ['STAIRS', 'STAIRS'],
      );
      expect(
        at(route, 1),
        'Llegaste a Piso 2. Toma las escaleras hacia Piso 3.',
      );
    });

    test('the start does not invent a direction', () {
      expect(
        service.start(corner(10, 10), 0, 'Cardiología', names).text,
        'Comienza tu recorrido hacia Cardiología.',
      );
      final up = path([node('a', 0, 0), node('b', 0, 0, '2')], ['ELEVATOR']);
      expect(
        service.start(up, 0, 'Cardiología', names),
        const VoiceInstruction(
          'Comienza tu recorrido hacia Cardiología. Toma el ascensor hacia Piso 2.',
          VoicePriority.floorChange,
        ),
      );
    });
  });
}
