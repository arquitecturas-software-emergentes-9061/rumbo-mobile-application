import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../navigation/application/indoor_navigation_cubit.dart';
import '../../navigation/domain/entities/indoor_navigation.dart';
import '../application/feedback_form_cubit.dart';
import '../application/feedback_outbox.dart';
import '../application/navigation_session_recorder.dart';
import '../domain/feedback.dart';
import '../domain/navigation_session.dart';

/// Feedback of the route screen: rate and report the trip, and what is still
/// to be delivered. Nothing here blocks the navigation.
class RouteFeedbackPanel extends StatefulWidget {
  const RouteFeedbackPanel({
    required this.navigation,
    required this.recorder,
    required this.outbox,
    required this.onRate,
    required this.onReport,
    this.clock = DateTime.now,
    super.key,
  });

  final IndoorNavigationState navigation;
  final NavigationSessionRecorder recorder;
  final FeedbackOutbox outbox;
  final void Function(NavigationSession session) onRate;
  final void Function(IncidentContext incident) onReport;
  final DateTime Function() clock;

  /// An older position may not be where the visitor is now.
  static const locationLifetime = Duration(minutes: 2);

  @override
  State<RouteFeedbackPanel> createState() => _RouteFeedbackPanelState();
}

class _RouteFeedbackPanelState extends State<RouteFeedbackPanel> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.outbox.flush());
  }

  IncidentLocation? _location(IndoorPosition? position, String siteId) {
    if (position == null ||
        position.siteId != siteId ||
        widget.clock().difference(position.observedAt) >
            RouteFeedbackPanel.locationLifetime) {
      return null;
    }
    return IncidentLocation(
      floorId: position.floorId,
      nodeId: position.nodeId,
      x: position.x,
      y: position.y,
    );
  }

  void _report(
    RecordedSessions recorded,
    String siteId,
    NavigationSession? session,
  ) => widget.onReport(
    IncidentContext(
      siteId: siteId,
      session: session,
      location: _location(recorded.position, siteId),
    ),
  );

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<NavigationSessionRecorder, RecordedSessions>(
    bloc: widget.recorder,
    builder: (context, recorded) => ListenableBuilder(
      listenable: widget.outbox,
      builder: (context, _) {
        final finished = recorded.finished;
        final target = widget.navigation.target;
        final items = widget.outbox.items;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (finished != null)
              _FinishedTrip(
                session: finished,
                rated: widget.outbox.rated(finished.id),
                ratingStatus: widget.outbox.ratingStatus(finished.id),
                onRate: () => widget.onRate(finished),
                onReport: () => _report(recorded, finished.siteId, finished),
                onSkip: widget.recorder.dismiss,
              )
            else if (target != null && !widget.navigation.arrived)
              TextButton.icon(
                icon: const Icon(Icons.report_problem_outlined),
                label: const Text('Reportar un problema'),
                onPressed: () =>
                    _report(recorded, target.siteId, recorded.current),
              ),
            if (items.isNotEmpty)
              _Undelivered(items: items, outbox: widget.outbox),
          ],
        );
      },
    ),
  );
}

class _FinishedTrip extends StatelessWidget {
  const _FinishedTrip({
    required this.session,
    required this.rated,
    required this.ratingStatus,
    required this.onRate,
    required this.onReport,
    required this.onSkip,
  });

  final NavigationSession session;
  final bool rated;
  final FeedbackStatus? ratingStatus;
  final VoidCallback onRate, onReport, onSkip;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            rated
                ? 'Gracias por calificar tu recorrido.'
                : switch (ratingStatus) {
                    FeedbackStatus.pending =>
                      'Calificación pendiente de envío.',
                    FeedbackStatus.rejected || FeedbackStatus.invalidLocation =>
                      'La calificación no se pudo enviar.',
                    null =>
                      '¿Cómo fue tu recorrido a ${session.destinationName}?',
                  },
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (!rated && ratingStatus == null)
            FilledButton.icon(
              icon: const Icon(Icons.star_outline),
              label: const Text('Calificar recorrido'),
              onPressed: onRate,
            ),
          OutlinedButton.icon(
            icon: const Icon(Icons.report_problem_outlined),
            label: const Text('Reportar un problema'),
            onPressed: onReport,
          ),
          TextButton(
            onPressed: onSkip,
            child: Text(rated || ratingStatus != null ? 'Cerrar' : 'Omitir'),
          ),
        ],
      ),
    ),
  );
}

class _Undelivered extends StatefulWidget {
  const _Undelivered({required this.items, required this.outbox});

  final List<FeedbackSubmission> items;
  final FeedbackOutbox outbox;

  @override
  State<_Undelivered> createState() => _UndeliveredState();
}

class _UndeliveredState extends State<_Undelivered> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('No se pudo completar. Reintenta.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final outbox = widget.outbox;
    final pending = widget.items
        .where((item) => item.status == FeedbackStatus.pending)
        .length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pending > 0) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  pending == 1
                      ? '1 envío pendiente'
                      : '$pending envíos pendientes',
                ),
              ),
              TextButton(
                onPressed: _busy ? null : () => _run(outbox.flush),
                child: Text(_busy ? 'Enviando…' : 'Reintentar'),
              ),
            ],
            for (final item in widget.items)
              if (item.status != FeedbackStatus.pending) ...[
                Text(
                  '${item.kind == FeedbackKind.rating ? 'Calificación' : 'Reporte'}: '
                  '${item.status == FeedbackStatus.invalidLocation ? 'su ubicación ya no está en el mapa.' : 'la clínica no pudo aceptarlo.'}',
                ),
                Wrap(
                  children: [
                    if (item.status == FeedbackStatus.invalidLocation)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => outbox.sendWithoutLocation(item.id),
                              ),
                        child: const Text('Enviar sin ubicación'),
                      ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(() => outbox.discard(item.id)),
                      child: const Text('Descartar'),
                    ),
                  ],
                ),
              ],
          ],
        ),
      ),
    );
  }
}
