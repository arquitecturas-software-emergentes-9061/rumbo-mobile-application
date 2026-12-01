import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../domain/entities/destination.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../application/indoor_navigation_cubit.dart';
import '../../../domain/entities/indoor_navigation.dart';
import '../../../infrastructure/data_sources/ar_platform_bridge.dart';
import '../../../infrastructure/data_sources/navigation_ar_coordinator.dart';
import '../../../domain/entities/indoor_site_map.dart';
import '../../../domain/repositories/site_map_repository.dart';
import '../../../application/voice_guidance_service.dart';
import '../../widgets/indoor_map_view.dart';
import '../../widgets/arrival_confirmation_sheet.dart';
import '../../widgets/map_origin_picker.dart';
import '../../widgets/voice_guidance_panel.dart';

class IndoorNavigationView extends StatefulWidget {
  const IndoorNavigationView({
    required this.navigation,
    this.destination,
    this.siteMaps,
    this.feedback,
    this.voice,
    super.key,
  });
  final IndoorNavigationCubit navigation;
  final Destination? destination;

  /// Approved geometry for the 2D map; without it the route is not drawn.
  final SiteMapRepository? siteMaps;

  /// Feedback of the trip, below the navigation.
  final Widget Function(IndoorNavigationState state)? feedback;

  /// Spoken guidance of the trip.
  final VoiceGuidanceService? voice;
  @override
  State<IndoorNavigationView> createState() => _IndoorNavigationViewState();
}

class _IndoorNavigationViewState extends State<IndoorNavigationView> {
  final _ar = const ArPlatformBridge();
  late final NavigationArCoordinator _coordinator;
  IndoorSiteMap? _map;
  String? _mapFor, _mapError;
  bool _loadingMap = false;
  bool _choosingOrigin = false;

  Future<void> _chooseOrigin(IndoorNavigationState state) async {
    final repository = widget.siteMaps;
    final target = state.target;
    if (repository == null || target == null || _choosingOrigin) return;
    setState(() => _choosingOrigin = true);
    try {
      final map = await repository.load(target.siteId);
      if (!mounted || widget.navigation.state.sessionId != state.sessionId) {
        return;
      }
      final selected = await showModalBottomSheet<(FloorMap, MapPoint)>(
        context: context,
        isScrollControlled: true,
        builder: (_) => MapOriginPicker(map: map, destinationId: target.nodeId),
      );
      if (!mounted ||
          selected == null ||
          widget.navigation.state.sessionId != state.sessionId) {
        return;
      }
      await widget.navigation.confirmMapOrigin(map, selected.$1, selected.$2);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo cargar el plano publicado. Reintenta.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _choosingOrigin = false);
    }
  }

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
    _coordinator = NavigationArCoordinator(
      widget.navigation,
      _ar,
      onTurn: widget.voice?.onArTurn,
      onTrackingPaused: widget.voice?.pauseArTurns,
    );
    _startAfterDestinationSelection();
  }

  @override
  void didUpdateWidget(covariant IndoorNavigationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.destination != oldWidget.destination) {
      _startAfterDestinationSelection();
    }
  }

  void _startAfterDestinationSelection() {
    if (widget.destination?.nodeId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startDestination();
    });
  }

  void _startDestination() {
    final destination = widget.destination;
    final site = destination?.siteId;
    final node = destination?.nodeId;
    if (destination == null || site == null || node == null) return;
    unawaited(
      widget.navigation.start(
        NavigationTarget(siteId: site, nodeId: node, name: destination.name),
      ),
    );
  }

  @override
  void dispose() {
    _coordinator.dispose();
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
      final destinationName = widget.destination?.name ?? state.target?.name;
      if (state.arrived && destinationName != null) {
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Icon(Icons.check_circle, size: 64, color: color.primary),
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              header: true,
              child: Text(
                'Llegaste a $destinationName',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => widget.navigation.stop(),
              child: const Text('Finalizar recorrido'),
            ),
            ?widget.feedback?.call(state),
          ],
        );
      }
      final hasSelectedDestination =
          widget.destination?.siteId != null &&
          widget.destination?.nodeId != null;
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
          if (destinationName != null) Text('Destino: $destinationName'),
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
                    LocationQuality.located =>
                      state.position?.userConfirmed == true
                          ? 'Punto de partida confirmado'
                          : 'Ubicación detectada',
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
            FilledButton.icon(
              icon: Icon(
                hasSelectedDestination ? Icons.my_location : Icons.search,
              ),
              label: Text(
                hasSelectedDestination
                    ? 'Buscar mi ubicación'
                    : 'Elegir destino',
              ),
              onPressed: hasSelectedDestination
                  ? _startDestination
                  : () => context.go('/search'),
            ),
          ],
          if (widget.voice case final voice?
              when state.sessionId.isNotEmpty) ...[
            const SizedBox(height: 8),
            VoiceGuidancePanel(voice: voice),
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
            ArPausedBanner(
              message: state.fallbackReason.isEmpty
                  ? state.message
                  : state.fallbackReason,
            ),
          ],
          if (state.canConfirmArrival && destinationName != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.where_to_vote_outlined),
              label: Text('Ya estoy en $destinationName'),
              onPressed: () async {
                final answer = await ArrivalConfirmationSheet.show(
                  context,
                  destinationName: destinationName,
                  detected: false,
                );
                if (mounted &&
                    answer == ArrivalAnswer.finish &&
                    widget.navigation.state.sessionId == state.sessionId) {
                  widget.navigation.confirmArrival();
                }
              },
            ),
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
            if (meters != null && meters > 0)
              Text('${meters.ceil()} m restantes según la ruta'),
            if (_ar.isSupportedPlatform)
              ArRetryButton(
                retry: state.mode == GuidanceMode.fallback,
                onPressed: widget.navigation.canOpenAr
                    ? _coordinator.open
                    : null,
                unavailableMessage: state.progress?.fraction == 1
                    ? 'Ya llegaste a tu destino.'
                    : !state.canGuide
                    ? 'Esperando una ubicación confiable para abrir la guía AR.'
                    : 'El plano necesita una escala confirmada para usar AR.',
              ),
          ],
          if (state.sessionId.isNotEmpty) ...[
            if (widget.siteMaps != null &&
                (!state.canGuide || state.position?.userConfirmed == true))
              OutlinedButton.icon(
                icon: const Icon(Icons.map_outlined),
                onPressed: _choosingOrigin ? null : () => _chooseOrigin(state),
                label: Text(
                  _choosingOrigin
                      ? 'Cargando plano…'
                      : 'Confirmar ubicación en el plano',
                ),
              ),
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
          ?widget.feedback?.call(state),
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
  const ArRetryButton({
    required this.retry,
    this.onPressed,
    this.unavailableMessage = 'Disponible cuando el seguimiento sea estable.',
    super.key,
  });
  final bool retry;
  final VoidCallback? onPressed;
  final String unavailableMessage;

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
            unavailableMessage,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ],
  );
}
