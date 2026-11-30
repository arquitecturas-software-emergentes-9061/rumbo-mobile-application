import 'package:flutter/material.dart';

import '../../../planning/presentation/published_plan_image.dart';
import '../../domain/entities/indoor_site_map.dart';
import 'indoor_map_view.dart';

class MapOriginPicker extends StatefulWidget {
  const MapOriginPicker({
    required this.map,
    required this.destinationId,
    super.key,
  });

  final IndoorSiteMap map;
  final String destinationId;

  @override
  State<MapOriginPicker> createState() => _MapOriginPickerState();
}

class _MapOriginPickerState extends State<MapOriginPicker> {
  late final _originIds = {
    for (final link in widget.map.links) link.sourceNodeId,
    for (final link in widget.map.links.where((link) => link.bidirectional))
      link.targetNodeId,
  }..remove(widget.destinationId);
  late final _floors = widget.map.floors
      .where(
        (floor) => floor.points.any((point) => _originIds.contains(point.id)),
      )
      .toList();
  int _floorIndex = 0;
  MapPoint? _selected;
  bool _missed = false;

  @override
  Widget build(BuildContext context) {
    if (_floors.isEmpty) {
      return const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'El plano publicado no tiene puntos de partida disponibles.',
          ),
        ),
      );
    }
    final floor = _floors[_floorIndex];
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Confirma tu punto de partida',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Text(
              'Ubica un espacio que reconozcas en el plano y toca el lugar donde estás. Quédate ahí hasta alinear la guía AR.',
            ),
            if (_floors.length > 1)
              DropdownButton<int>(
                value: _floorIndex,
                isExpanded: true,
                items: [
                  for (final (i, plan) in _floors.indexed)
                    DropdownMenuItem(value: i, child: Text(plan.name)),
                ],
                onChanged: (i) => setState(() {
                  _floorIndex = i!;
                  _selected = null;
                  _missed = false;
                }),
              ),
            AspectRatio(
              aspectRatio: (floor.width / floor.height).clamp(0.75, 1.6),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final fit = MapFit.of(constraints.biggest, floor);
                  return InteractiveViewer(
                    maxScale: 4,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (event) =>
                          _pick(floor, fit, event.localPosition),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: IndoorMapPainter(
                                floor: floor,
                                primary: scheme.primary,
                                ink: scheme.onSurface,
                              ),
                            ),
                          ),
                          Positioned.fromRect(
                            rect: Rect.fromPoints(
                              fit.point(0, 0),
                              fit.point(floor.width, floor.height),
                            ),
                            child: PublishedPlanImage(
                              siteId: widget.map.siteId,
                              modelVersion: widget.map.modelVersionId,
                              planId: floor.planVersionId,
                              floorName: floor.name,
                            ),
                          ),
                          if (_selected case final selected?)
                            _marker(fit.point(selected.x, selected.y)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_missed)
              const Text(
                'Toca cerca de un acceso o pasillo del plano.',
                textAlign: TextAlign.center,
              ),
            if (_selected?.label case final name?)
              Text(name, textAlign: TextAlign.center),
            FilledButton.icon(
              onPressed: _selected == null
                  ? null
                  : () => Navigator.pop(context, (floor, _selected!)),
              icon: const Icon(Icons.my_location),
              label: const Text('Estoy en este punto'),
            ),
          ],
        ),
      ),
    );
  }

  void _pick(FloorMap floor, MapFit fit, Offset tap) {
    MapPoint? point;
    var closest = (fit.scale * .9 / floor.metersPerUnit).clamp(14.0, 36.0);
    for (final candidate in floor.points) {
      if (!_originIds.contains(candidate.id)) continue;
      final distance = (tap - fit.point(candidate.x, candidate.y)).distance;
      if (distance >= closest) continue;
      closest = distance;
      point = candidate;
    }
    setState(() {
      _selected = point;
      _missed = point == null;
    });
  }

  Widget _marker(Offset at) => Positioned(
    left: at.dx - 16,
    top: at.dy - 31,
    child: Icon(
      Icons.location_on,
      size: 32,
      color: Theme.of(context).colorScheme.primary,
      semanticLabel: 'Tu punto de partida',
    ),
  );
}
