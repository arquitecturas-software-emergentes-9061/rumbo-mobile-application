import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_navigation.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/indoor_site_map.dart';
import 'package:rumbo_mobile_application/navigation/presentation/widgets/indoor_map_view.dart';
import '../map_fixtures.dart';

Widget app(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

IndoorMapViewState mapState(WidgetTester tester) =>
    tester.state<IndoorMapViewState>(find.byType(IndoorMapView));

Future<void> show(
  WidgetTester tester, {
  IndoorSiteMap? map,
  PublishedRoute? path,
  IndoorPosition? position,
  int? segment,
  bool invalid = false,
}) => tester.pumpWidget(
  app(
    IndoorMapView(
      map: map ?? siteMap(),
      route: path ?? multiFloorRoute(),
      position: position,
      segmentIndex: segment,
      invalid: invalid,
    ),
  ),
);

void main() {
  const screens = {
    'small phone': Size(320, 568),
    'large phone': Size(412, 915),
    'tablet': Size(800, 1280),
    'landscape phone': Size(915, 412),
  };
  for (final entry in screens.entries) {
    testWidgets('draws the route without overflow on a ${entry.key}', (
      tester,
    ) async {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester, position: here('a'), segment: 0);
      expect(tester.takeException(), isNull);
      final box = tester.getSize(find.byType(InteractiveViewer));
      expect(box.width, lessThanOrEqualTo(entry.value.width));
      // 100 × 60 plan, kept between portrait and wide limits.
      expect(box.width / box.height, closeTo(1.6, 0.01));
      expect(find.text('Piso 1'), findsWidgets);
      expect(find.text('Mapa 2D activo'), findsOneWidget);
    });
  }

  testWidgets('opens on the visitor floor and lists the floors of the route', (
    tester,
  ) async {
    await show(tester, position: here('e2'));
    expect(mapState(tester).floorKey, ('f2', 'p2'));
    expect(find.text('Piso 1'), findsOneWidget);
    expect(find.text('Piso 2 · estás aquí'), findsOneWidget);
  });

  testWidgets('changing floor keeps the route and the visitor', (tester) async {
    await show(tester, position: here('a'), segment: 1);
    final before = mapState(tester).drawing;
    await tester.tap(find.text('Piso 2'));
    await tester.pump();
    final state = mapState(tester);
    expect(state.floorKey, ('f2', 'p2'));
    expect(state.drawing, same(before));
    expect(find.text('Piso 1 · estás aquí'), findsOneWidget);
    await tester.tap(find.byTooltip('Centrar en mi ubicación'));
    await tester.pump();
    expect(mapState(tester).floorKey, ('f1', 'p1'));
  });

  testWidgets('announces the elevator and jumps to the next floor', (
    tester,
  ) async {
    await show(tester, position: here('b'));
    expect(find.text('Toma el ascensor hasta Piso 2'), findsOneWidget);
    await tester.tap(find.text('Ver piso'));
    await tester.pump();
    expect(mapState(tester).floorKey, ('f2', 'p2'));
    expect(find.text('Toma el ascensor hasta Piso 2'), findsNothing);
  });

  testWidgets('zooms in and out within limits from the map buttons', (
    tester,
  ) async {
    await show(tester, position: here('a'));
    IconButton button(String tip) => tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(tip),
        matching: find.byType(IconButton),
      ),
    );
    expect(button('Alejar').onPressed, isNull);
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byTooltip('Acercar'));
      await tester.pump();
    }
    expect(mapState(tester).zoom, IndoorMapViewState.maxZoom);
    expect(button('Acercar').onPressed, isNull);
    await tester.tap(find.byTooltip('Alejar'));
    await tester.pump();
    expect(mapState(tester).zoom, closeTo(4 / 1.5, 1e-9));
  });

  testWidgets('centering keeps the zoom and brings the visitor into view', (
    tester,
  ) async {
    await show(tester, position: here('b'));
    await tester.tap(find.byTooltip('Acercar'));
    await tester.pump();
    await tester.tap(find.byTooltip('Centrar en mi ubicación'));
    await tester.pump();
    final state = mapState(tester);
    expect(state.zoom, closeTo(1.5, 1e-9));
    final viewport = tester.getSize(find.byType(InteractiveViewer));
    final fit = MapFit.of(viewport, state.floor!);
    final onScreen = MatrixUtils.transformPoint(
      state.transform.value,
      fit.point(80, 30),
    );
    expect(onScreen.dx, inInclusiveRange(0, viewport.width));
    expect(onScreen.dy, inInclusiveRange(0, viewport.height));
  });

  testWidgets('warns instead of drawing a leg through a wall', (tester) async {
    await show(tester, path: route(['a', 'off'], links: ['bad']));
    expect(mapState(tester).drawing.legs, isEmpty);
    expect(
      find.text(
        'Ocultamos tramos que atraviesan muros del plano aprobado. Reintenta la ruta.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('describes the floor for screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, position: here('a'));
    expect(
      find.bySemanticsLabel(RegExp('Mapa de Piso 1, 3 tramos de ruta')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('without a position the centering button is disabled', (
    tester,
  ) async {
    await show(tester);
    final button = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('Centrar en mi ubicación'),
        matching: find.byType(IconButton),
      ),
    );
    expect(button.onPressed, isNull);
    expect(mapState(tester).floorKey, ('f1', 'p1'));
  });
}
