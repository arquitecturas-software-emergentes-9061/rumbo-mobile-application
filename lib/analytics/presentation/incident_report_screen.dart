import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../application/feedback_form_cubit.dart';
import '../application/feedback_outbox.dart';
import '../domain/feedback.dart';
import 'feedback_form_widgets.dart';

/// Report of a problem on the way (PR-355).
class IncidentReportScreen extends StatelessWidget {
  const IncidentReportScreen({
    required this.outbox,
    required this.incident,
    super.key,
  });

  final FeedbackOutbox outbox;
  final IncidentContext incident;

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => IncidentFormCubit(outbox, incident),
    child: Scaffold(
      appBar: AppBar(title: const Text('Reportar un problema')),
      body: BlocBuilder<IncidentFormCubit, FeedbackFormState>(
        builder: (context, state) {
          final form = context.read<IncidentFormCubit>();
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
                      '¿Qué problema encontraste?',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final category in IncidentCategory.values)
                          ChoiceChip(
                            label: Text(category.label),
                            selected: state.category == category,
                            onSelected: state.submitting
                                ? null
                                : (_) => form.category(category),
                          ),
                      ],
                    ),
                    if (state.showErrors && state.category == null)
                      const FeedbackError('Elige el tipo de problema.'),
                    const SizedBox(height: 16),
                    if (incident.location != null)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Incluir mi ubicación'),
                        subtitle: const Text(
                          'El punto del mapa donde estás ahora.',
                        ),
                        value: state.shareLocation,
                        onChanged: state.submitting ? null : form.shareLocation,
                      )
                    else
                      const Text(
                        'No hay una ubicación confiable: el reporte se enviará sin ella.',
                      ),
                    const SizedBox(height: 16),
                    FeedbackFormFooter(
                      form: form,
                      state: state,
                      sendLabel: 'Enviar reporte',
                    ),
                  ],
          );
        },
      ),
    ),
  );
}
