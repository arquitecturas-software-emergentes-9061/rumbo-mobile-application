import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../application/feedback_form_cubit.dart';
import '../application/feedback_outbox.dart';
import '../domain/navigation_session.dart';
import 'feedback_form_widgets.dart';

/// Rating of a finished trip (PR-354).
class RouteRatingScreen extends StatelessWidget {
  const RouteRatingScreen({
    required this.outbox,
    required this.session,
    super.key,
  });

  final FeedbackOutbox outbox;
  final NavigationSession session;

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => RatingFormCubit(outbox, session),
    child: Scaffold(
      appBar: AppBar(title: const Text('Calificar recorrido')),
      body: BlocBuilder<RatingFormCubit, FeedbackFormState>(
        builder: (context, state) {
          final form = context.read<RatingFormCubit>();
          return ListView(
            padding: const EdgeInsets.all(24),
            children: state.done
                ? [
                    FeedbackResult(
                      form: form,
                      state: state,
                      onClose: () => Navigator.of(context).pop(),
                    ),
                  ]
                : [
                    Text(
                      '¿Cómo fue el guiado hacia ${session.destinationName}?',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        for (var value = 1; value <= 5; value++)
                          _Star(
                            value: value,
                            score: state.score,
                            onPressed: state.submitting
                                ? null
                                : () => form.score(value),
                          ),
                      ],
                    ),
                    if (state.showErrors && state.score == null)
                      const FeedbackError('Elige de 1 a 5 estrellas.'),
                    const SizedBox(height: 24),
                    FeedbackFormFooter(
                      form: form,
                      state: state,
                      sendLabel: 'Enviar calificación',
                    ),
                  ],
          );
        },
      ),
    ),
  );
}

class _Star extends StatelessWidget {
  const _Star({
    required this.value,
    required this.score,
    required this.onPressed,
  });

  final int value;
  final int? score;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: score == value,
    child: IconButton(
      iconSize: 36,
      tooltip: value == 1 ? '1 estrella' : '$value estrellas',
      color: Theme.of(context).colorScheme.primary,
      onPressed: onPressed,
      icon: Icon(value <= (score ?? 0) ? Icons.star : Icons.star_border),
    ),
  );
}
