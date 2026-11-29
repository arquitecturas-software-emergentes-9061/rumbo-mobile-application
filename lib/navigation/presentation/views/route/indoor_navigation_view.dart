import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../../../domain/entities/destination.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../application/indoor_navigation_cubit.dart';
import '../../../domain/entities/indoor_navigation.dart';
import '../../../infrastructure/data_sources/ar_platform_bridge.dart';
import '../../../infrastructure/data_sources/navigation_ar_coordinator.dart';
import '../../../domain/entities/indoor_site_map.dart';
import '../../../domain/repositories/site_map_repository.dart';
import '../../widgets/indoor_map_view.dart';

class IndoorNavigationView extends StatefulWidget {
  const IndoorNavigationView({
    required this.navigation,
    this.destination,
    this.siteMaps,
    super.key,
  });
  final IndoorNavigationCubit navigation;
  final Destination? destination;

  /// Approved geometry for the 2D map; without it the route is not drawn.
  final SiteMapRepository? siteMaps;
  @override
  State<IndoorNavigationView> createState() => _IndoorNavigationViewState();
}

class _IndoorNavigationViewState extends State<IndoorNavigationView> {
  final _site = TextEditingController(), _destination = TextEditingController();
  final _ar = const ArPlatformBridge();
  late final NavigationArCoordinator _coordinator;
  bool _avoidStairs = false;
  IndoorSiteMap? _map;
  String? _mapFor, _mapError;
  bool _loadingMap = false;

  /// Loads the published model once per site and model version of the route.
  void _ensureMap(PublishedRoute? route) {
    final repository = widget.siteMaps;
    if (route == null || repository == null) return;
    final key = '${route.siteId}|${route.modelVersionId}';
    if (_mapFor == key) return;
    _mapFor = key;
    _loadingMap = true;
    _mapError = null;
    repository
        .load(route.siteId)
        .then(
          (map) {
            if (!mounted || _mapFor != key) return;
            setState(() {
              _map = map;
              _loadingMap = false;
            });
          },
          onError: (Object _) {
            if (!mounted || _mapFor != key) return;
            setState(() {
              _loadingMap = false;
              _mapError =
                  'No pudimos cargar el plano publicado para dibujar la ruta.';
            });
          },
        );
  }

  Widget _mapSection(IndoorNavigationState state) {
    final route = state.route!;
    final map = _map;
    if (map != null &&
        map.siteId == route.siteId &&
        map.modelVersionId == route.modelVersionId) {
      return IndoorMapView(
        map: map,
        route: route,
        position: state.position,
        segmentIndex: state.progress?.segmentIndex,
        showPosition: state.canGuide,
        invalid: state.routeInvalid,
      );
    }
    if (_loadingMap) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('Cargando el plano publicado…')),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _mapError ??
                  'El mapa 2D no está disponible para esta ruta. '
                      'Sigue las indicaciones de texto.',
            ),
            if (widget.siteMaps != null)
              TextButton(
                onPressed: () => setState(() => _mapFor = null),
                child: const Text('Reintentar mapa'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _site.text = widget.destination?.siteId ?? '';
    _destination.text = widget.destination?.nodeId ?? '';
    _coordinator = NavigationArCoordinator(widget.navigation, _ar);
  }

  @override
  void didUpdateWidget(covariant IndoorNavigationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.destination != oldWidget.destination) {
      _site.text = widget.destination?.siteId ?? '';
      _destination.text = widget.destination?.nodeId ?? '';
    }
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _site.dispose();
    _destination.dispose();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<IndoorNavigationCubit, IndoorNavigationState>(
    bloc: widget.navigation,
    builder: (context, state) {
      _ensureMap(state.route);
      final color = Theme.of(context).colorScheme;
      final meters = state.canGuide
          ? state.route?.remainingMeters(state.progress?.nodeIndex ?? 0)
          : null;
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Tu recorrido',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    state.quality == LocationQuality.located
                        ? Icons.location_on
                        : Icons.location_searching,
                    color: color.primary,
                    size: 32,
                  ),
                  const SizedBox(height: 12),
                  Text(switch (state.quality) {
                    LocationQuality.searching => 'Buscando tu ubicación',
                    LocationQuality.located => 'Ubicación detectada',
                    LocationQuality.lowConfidence => 'Ubicación no confiable',
                    LocationQuality.signalLost => 'Señal perdida',
                    LocationQuality.error => 'No pudimos localizarte',
                  }, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Semantics(liveRegion: true, child: Text(state.message)),
                  if (state.recalculating)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator(),
                    ),
                ],
              ),
            ),
          ),
          if (state.sessionId.isEmpty ||
              (widget.destination?.nodeId != null &&
                  state.target?.nodeId != widget.destination?.nodeId)) ...[
            const SizedBox(height: 16),
            const Text(
              'Selecciona un destino del directorio para comenzar. Necesitamos reconocer tu ubicación antes de guiarte.',
            ),
            if (kDebugMode) ...[
              TextField(
                controller: _site,
                decoration: const InputDecoration(
                  labelText: 'Identificador de sede',
                ),
              ),
              TextField(
                controller: _destination,
                decoration: const InputDecoration(
                  labelText: 'Nodo destino publicado',
                ),
              ),
              SwitchListTile(
                title: const Text('Evitar escaleras'),
                value: _avoidStairs,
                onChanged: (v) => setState(() => _avoidStairs = v),
              ),
            ],
            FilledButton.icon(
              icon: const Icon(Icons.bluetooth_searching),
              label: const Text('Buscar mi ubicación'),
              onPressed: () {
                if (_site.text.trim().isEmpty ||
                    _destination.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Selecciona un destino con sede y nodo publicados.',
                      ),
                    ),
                  );
                  return;
                }
                unawaited(
                  widget.navigation.start(
                    NavigationTarget(
                      siteId: _site.text.trim(),
                      nodeId: _destination.text.trim(),
                      name: widget.destination?.name ?? 'Destino seleccionado',
                      preferences: MobilityPreferences(
                        avoidStairs: _avoidStairs,
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
          if (state.routeInvalid && !state.recalculating)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'No hay una ruta vigente para continuar. Revisa tu ubicación y reintenta.',
                ),
              ),
            ),
          if (state.mode == GuidanceMode.fallback) ...[
            const SizedBox(height: 16),
            ArPausedBanner(message: state.message),
          ],
          if (state.route != null) ...[
            if (state.routeInvalid)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Ruta suspendida. Espera una nueva ruta válida antes de continuar.',
                  ),
                ),
              ),
            _mapSection(state),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: state.progress?.fraction ?? 0),
            Text('Destino: ${state.target?.name ?? ''}'),
            if (meters != null && meters > 0)
              Text('${meters.ceil()} m restantes según la ruta'),
            if (_ar.isSupportedPlatform)
              ArRetryButton(
                retry: state.mode == GuidanceMode.fallback,
                onPressed: widget.navigation.canOpenAr
                    ? _coordinator.open
                    : null,
              ),
          ],
          if (state.sessionId.isNotEmpty) ...[
            TextButton(
              onPressed: () async {
                await widget.navigation.relocate();
              },
              child: const Text('Volver a localizar'),
            ),
            OutlinedButton(
              onPressed:
                  state.quality == LocationQuality.located &&
                      !state.recalculating
                  ? () => widget.navigation.recalculate(retry: true)
                  : null,
              child: const Text('Reintentar ruta'),
            ),
            TextButton(
              onPressed: () => widget.navigation.stop(),
              child: const Text('Finalizar recorrido'),
            ),
          ],
        ],
      );
    },
  );
}

/// Continuity notice shown when the AR guide pauses and the 2D map takes over.
class ArPausedBanner extends StatelessWidget {
  const ArPausedBanner({required this.message, super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: scheme.primary),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.videocam_off_outlined, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'AR en pausa',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      message.isEmpty
                          ? 'La cámara no puede seguir tu entorno. Continúas con el mapa 2D.'
                          : message,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Se conservan tu destino y tu recorrido.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens AR, or offers to retry it after a pause; explains when it is not ready.
class ArRetryButton extends StatelessWidget {
  const ArRetryButton({required this.retry, this.onPressed, super.key});
  final bool retry;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FilledButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.view_in_ar),
        label: Text(retry ? 'Reintentar AR' : 'Ver en AR'),
      ),
      if (onPressed == null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Disponible cuando el seguimiento sea estable.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ],
  );
}
