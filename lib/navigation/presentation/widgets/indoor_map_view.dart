import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../planning/presentation/published_plan_image.dart';
import '../../domain/entities/indoor_navigation.dart';
import '../../domain/entities/indoor_site_map.dart';
import '../../domain/services/route_map_service.dart';

typedef FloorKey = (String floorId, String planVersionId);

/// 2D map of the active floor: approved walls and doors, the validated route,
/// the visitor and the destination, with zoom, centering and floor switching.
class IndoorMapView extends StatefulWidget {
  const IndoorMapView({
    required this.map,
    required this.route,
    this.position,
    this.segmentIndex,
    this.showPosition = true,
    this.invalid = false,
    this.service = const RouteMapService(),
    super.key,
  });
  final IndoorSiteMap map;
  final PublishedRoute route;
  final IndoorPosition? position;
  final int? segmentIndex;
  final bool showPosition, invalid;
  final RouteMapService service;

  @override
  State<IndoorMapView> createState() => IndoorMapViewState();
}

class IndoorMapViewState extends State<IndoorMapView> {
  static const minZoom = 1.0, maxZoom = 4.0;
  final transform = TransformationController();
  late RouteDrawing drawing;
  FloorKey? _chosen;
  Size _viewport = Size.zero;

  @override
  void initState() {
    super.initState();
    drawing = widget.service.plan(widget.route, widget.map);
  }

  @override
  void didUpdateWidget(covariant IndoorMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route != widget.route || oldWidget.map != widget.map) {
      drawing = widget.service.plan(widget.route, widget.map);
      if (_chosen != null && !drawing.floors.contains(_chosen)) _chosen = null;
    }
  }

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  FloorKey? get _positionFloor {
    final p = widget.position;
    return p == null ? null : (p.floorId, p.planVersionId);
  }

  /// The floor on screen: the one the visitor picked, else where they are,
  /// else where the route starts.
  FloorKey get floorKey {
    if (_chosen != null) return _chosen!;
    final here = _positionFloor;
    if (here != null && widget.map.floor(here.$1, here.$2) != null) return here;
    return drawing.floors.first;
  }

  FloorMap? get floor => widget.map.floor(floorKey.$1, floorKey.$2);

  double get zoom => transform.value.getMaxScaleOnAxis();

  void selectFloor(FloorKey key) => setState(() {
    _chosen = key == _positionFloor ? null : key;
    transform.value = Matrix4.identity();
  });

  void zoomBy(double factor) {
    final next = (zoom * factor).clamp(minZoom, maxZoom);
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    final focus = transform.toScene(center);
    transform.value = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(next, next, 1, 1)
      ..translateByDouble(-focus.dx, -focus.dy, 0, 1);
    setState(() {});
  }

  /// Back to the visitor's floor, centered on them, keeping the zoom level.
  void center() {
    setState(() => _chosen = null);
    final p = widget.position, plan = floor;
    if (p == null || plan == null || _viewport.isEmpty) return;
    final fit = MapFit.of(_viewport, plan);
    final at = fit.point(p.x, p.y);
    final scale = zoom;
    final dx = (_viewport.width / 2 - at.dx * scale).clamp(
      _viewport.width * (1 - scale),
      0.0,
    );
    final dy = (_viewport.height / 2 - at.dy * scale).clamp(
      _viewport.height * (1 - scale),
      0.0,
    );
    transform.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  String _floorName(FloorKey key) =>
      widget.map.floor(key.$1, key.$2)?.name ?? 'Piso sin nombre';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final plan = floor;
    final key = floorKey;
    final here = _positionFloor;
    final changes = drawing.changes
        .where((c) => (c.from.floorId, c.from.planVersionId) == key)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (drawing.floors.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final option in drawing.floors)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(
                        option == here
                            ? '${_floorName(option)} · estás aquí'
                            : _floorName(option),
                      ),
                      selected: option == key,
                      onSelected: (_) => selectFloor(option),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        AspectRatio(
          aspectRatio: plan == null
              ? 4 / 3
              : (plan.width / plan.height).clamp(0.75, 1.6),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surface,
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(16),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: LayoutBuilder(
                builder: (context, box) {
                  _viewport = box.biggest;
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: plan == null
                            ? const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Text(
                                    'Este piso no está en el plano publicado.',
                                  ),
                                ),
                              )
                            : InteractiveViewer(
                                transformationController: transform,
                                minScale: minZoom,
                                maxScale: maxZoom,
                                onInteractionEnd: (_) => setState(() {}),
                                child: Semantics(
                                  label: _describe(plan, changes),
                                  child: Stack(
                                    children: [
                                      Positioned.fromRect(
                                        rect: Rect.fromPoints(
                                          MapFit.of(
                                            box.biggest,
                                            plan,
                                          ).point(0, 0),
                                          MapFit.of(
                                            box.biggest,
                                            plan,
                                          ).point(plan.width, plan.height),
                                        ),
                                        child: PublishedPlanImage(
                                          siteId: widget.map.siteId,
                                          modelVersion:
                                              widget.map.modelVersionId,
                                          planId: plan.planVersionId,
                                          floorName: plan.name,
                                        ),
                                      ),
                                      Positioned.fill(
                                        child: CustomPaint(
                                          painter: IndoorMapPainter(
                                            floor: plan,
                                            drawing: drawing,
                                            route: widget.route,
                                            position:
                                                widget.showPosition &&
                                                    here == key
                                                ? widget.position
                                                : null,
                                            segmentIndex: widget.segmentIndex,
                                            invalid: widget.invalid,
                                            primary: scheme.primary,
                                            ink: scheme.onSurface,
                                            background: false,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                      Positioned(
                        left: 10,
                        top: 10,
                        child: _Tag(
                          icon: Icons.layers_outlined,
                          text: plan?.name ?? 'Piso',
                        ),
                      ),
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Column(
                          children: [
                            _MapButton(
                              icon: Icons.my_location,
                              tooltip: 'Centrar en mi ubicación',
                              onPressed: widget.position == null
                                  ? null
                                  : center,
                            ),
                            _MapButton(
                              icon: Icons.add,
                              tooltip: 'Acercar',
                              onPressed: zoom < maxZoom
                                  ? () => zoomBy(1.5)
                                  : null,
                            ),
                            _MapButton(
                              icon: Icons.remove,
                              tooltip: 'Alejar',
                              onPressed: zoom > minZoom
                                  ? () => zoomBy(1 / 1.5)
                                  : null,
                            ),
                          ],
                        ),
                      ),
                      const Positioned(
                        left: 10,
                        bottom: 10,
                        child: _Tag(icon: Icons.circle, text: 'Mapa 2D activo'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        for (final change in changes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Icon(_changeIcon(change.kind), size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_changeVerb(change.kind)} hasta '
                    '${_floorName((change.to.floorId, change.to.planVersionId))}',
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      selectFloor((change.to.floorId, change.to.planVersionId)),
                  child: const Text('Ver piso'),
                ),
              ],
            ),
          ),
        if (!drawing.complete)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _rejectionText(drawing.rejected.values.toSet()),
              style: TextStyle(color: scheme.error),
            ),
          ),
      ],
    );
  }

  String _describe(FloorMap plan, List<FloorChange> changes) {
    final legs = drawing.on(plan.floorId, plan.planVersionId).length;
    final parts = [
      'Mapa de ${plan.name}',
      legs == 0 ? 'sin tramos de ruta en este piso' : '$legs tramos de ruta',
      if (changes.isNotEmpty) 'con cambio de piso',
    ];
    return parts.join(', ');
  }

  static String _rejectionText(Set<LegRejection> reasons) {
    if (reasons.contains(LegRejection.modelVersion)) {
      return 'La ruta corresponde a otra versión del mapa. Reintenta la ruta para dibujarla.';
    }
    if (reasons.contains(LegRejection.crossesWall)) {
      return 'Ocultamos tramos que atraviesan muros del plano aprobado. Reintenta la ruta.';
    }
    return 'Algunos tramos no coinciden con el mapa publicado y no se dibujan.';
  }

  static IconData _changeIcon(String? kind) => switch (kind) {
    'ELEVATOR' => Icons.elevator_outlined,
    'RAMP' => Icons.accessible_forward,
    _ => Icons.stairs_outlined,
  };

  static String _changeVerb(String? kind) => switch (kind) {
    'ELEVATOR' => 'Toma el ascensor',
    'RAMP' => 'Sigue la rampa',
    _ => 'Usa las escaleras',
  };
}

/// Fits a floor plan inside the viewport keeping its proportions.
class MapFit {
  const MapFit(this.scale, this.offset);
  final double scale;
  final Offset offset;
  static const padding = 16.0;

  factory MapFit.of(Size size, FloorMap floor) {
    final scale = math.max(
      0.0001,
      math.min(
        (size.width - padding * 2) / floor.width,
        (size.height - padding * 2) / floor.height,
      ),
    );
    return MapFit(
      scale,
      Offset(
        (size.width - floor.width * scale) / 2,
        (size.height - floor.height * scale) / 2,
      ),
    );
  }

  Offset point(double x, double y) => offset + Offset(x * scale, y * scale);
}

class IndoorMapPainter extends CustomPainter {
  IndoorMapPainter({
    required this.floor,
    this.drawing,
    this.route,
    required this.primary,
    required this.ink,
    this.position,
    this.segmentIndex,
    this.invalid = false,
    this.background = true,
  });
  final FloorMap floor;
  final RouteDrawing? drawing;
  final PublishedRoute? route;
  final IndoorPosition? position;
  final int? segmentIndex;
  final bool invalid;
  final bool background;
  final Color primary, ink;

  static const doorColor = Color(0xFF2E9E6B);
  static const positionColor = Color(0xFFF08A24);
  static const destinationColor = Color(0xFF1E8E3E);

  @override
  void paint(Canvas canvas, Size size) {
    final fit = MapFit.of(size, floor);
    Offset p(double x, double y) => fit.point(x, y);
    if (background) {
      canvas.drawRect(
        Rect.fromPoints(p(0, 0), p(floor.width, floor.height)),
        Paint()..color = ink.withValues(alpha: 0.03),
      );
    }
    final wall = Paint()
      ..color = ink.withValues(alpha: 0.85)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.square;
    final door = Paint()
      ..color = doorColor
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (final item in floor.walls) {
      final pieces = RouteMapService.wallPieces(item);
      for (final s in pieces.solid) {
        canvas.drawLine(p(s.x1, s.y1), p(s.x2, s.y2), wall);
      }
      for (final s in pieces.openings) {
        _dashed(canvas, p(s.x1, s.y1), p(s.x2, s.y2), door, 3, 3);
      }
    }
    final node = Paint()..color = ink.withValues(alpha: 0.25);
    for (final point in floor.points) {
      if (point.label != null) {
        canvas.drawCircle(p(point.x, point.y), 2.5, node);
        _label(canvas, p(point.x, point.y), point.label!);
      }
    }

    final current = segmentIndex ?? 0;
    for (final leg
        in drawing?.on(floor.floorId, floor.planVersionId) ??
            const <DrawnLeg>[]) {
      final s = leg.segment;
      final done = leg.index < current;
      final paint = Paint()
        ..color = invalid
            ? ink.withValues(alpha: 0.3)
            : done
            ? primary.withValues(alpha: 0.35)
            : primary
        ..strokeWidth = leg.index == current ? 6 : 4
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(p(s.x1, s.y1), p(s.x2, s.y2), paint);
    }

    for (final change in drawing?.changes ?? const <FloorChange>[]) {
      for (final end in [change.from, change.to]) {
        if (end.floorId != floor.floorId ||
            end.planVersionId != floor.planVersionId) {
          continue;
        }
        final c = p(end.x, end.y);
        final rect = Rect.fromCenter(center: c, width: 16, height: 16);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(3)),
          Paint()..color = Colors.white,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(3)),
          Paint()
            ..color = primary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
    }

    final start = route?.nodes.first, end = route?.nodes.last;
    if (start != null && _here(start)) {
      canvas.drawCircle(
        p(start.x, start.y),
        6,
        Paint()
          ..color = primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
    if (end != null && _here(end)) {
      final c = p(end.x, end.y);
      canvas.drawCircle(c, 10, Paint()..color = destinationColor);
      canvas.drawCircle(c, 4, Paint()..color = Colors.white);
    }
    final me = position;
    if (me != null) {
      final c = p(me.x, me.y);
      canvas.drawCircle(
        c,
        16,
        Paint()..color = positionColor.withValues(alpha: 0.2),
      );
      canvas.drawCircle(c, 8, Paint()..color = Colors.white);
      canvas.drawCircle(c, 6, Paint()..color = positionColor);
    }
  }

  bool _here(RouteNode node) =>
      node.floorId == floor.floorId &&
      node.planVersionId == floor.planVersionId;

  void _label(Canvas canvas, Offset at, String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 9, color: ink.withValues(alpha: 0.6)),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 90);
    painter.paint(canvas, at + Offset(-painter.width / 2, 5));
  }

  static void _dashed(
    Canvas canvas,
    Offset a,
    Offset b,
    Paint paint,
    double dash,
    double gap,
  ) {
    final length = (b - a).distance;
    if (length == 0) return;
    final step = (b - a) / length;
    for (var d = 0.0; d < length; d += dash + gap) {
      canvas.drawLine(
        a + step * d,
        a + step * math.min(d + dash, length),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant IndoorMapPainter old) =>
      old.floor != floor ||
      old.drawing != drawing ||
      old.route != route ||
      old.position != position ||
      old.segmentIndex != segmentIndex ||
      old.invalid != invalid ||
      old.background != background ||
      old.primary != primary;
}

class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: IconButton.outlined(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        backgroundColor: Theme.of(context).colorScheme.surface,
      ),
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.92),
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: scheme.primary),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
