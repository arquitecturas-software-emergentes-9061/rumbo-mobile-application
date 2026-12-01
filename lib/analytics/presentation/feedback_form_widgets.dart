import 'package:flutter/material.dart';

import '../application/feedback_form_cubit.dart';
import '../application/feedback_outbox.dart';
import '../domain/feedback.dart';

/// Comment, consent and send button shared by the feedback forms.
class FeedbackFormFooter extends StatelessWidget {
  const FeedbackFormFooter({
    required this.form,
    required this.state,
    required this.sendLabel,
    super.key,
  });

  final FeedbackFormCubit form;
  final FeedbackFormState state;
  final String sendLabel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        key: const ValueKey('feedback-comment'),
        enabled: !state.submitting,
        minLines: 3,
        maxLines: 6,
        onChanged: form.comment,
        decoration: InputDecoration(
          labelText: 'Comentario (opcional)',
          helperText: 'No incluyas datos personales ni de salud.',
          border: const OutlineInputBorder(),
          counterText: '${state.commentLength}/$maxCommentLength',
          errorText: state.commentTooLong
              ? 'El comentario admite hasta $maxCommentLength caracteres.'
              : null,
        ),
      ),
      if (state.needsConsent)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: state.consent,
          onChanged: state.submitting
              ? null
              : (value) => form.consent(value ?? false),
          title: Text(
            state.shareLocation
                ? 'Acepto compartir mi comentario y mi ubicación con la clínica.'
                : 'Acepto compartir mi comentario con la clínica.',
          ),
        ),
      if (state.showErrors && state.missingConsent)
        const FeedbackError('Marca tu consentimiento o quita esos datos.'),
      if (state.outcome == FeedbackOutcome.full)
        const FeedbackError(
          'Tienes demasiados envíos pendientes. Reinténtalos antes de agregar otro.',
        ),
      if (state.outcome == FeedbackOutcome.notStored)
        const FeedbackError('No se pudo guardar. Inténtalo de nuevo.'),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: state.submitting ? null : form.submit,
        child: Text(state.submitting ? 'Enviando…' : sendLabel),
      ),
    ],
  );
}

class FeedbackError extends StatelessWidget {
  const FeedbackError(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );
}

/// What happened with the feedback, in the place of the form.
class FeedbackResult extends StatelessWidget {
  const FeedbackResult({
    required this.form,
    required this.state,
    required this.onClose,
    super.key,
  });

  final FeedbackFormCubit form;
  final FeedbackFormState state;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (state.outcome) {
      FeedbackOutcome.sent => (
        Icons.check_circle_outline,
        '¡Gracias! Recibimos tu opinión.',
      ),
      FeedbackOutcome.alreadyRated => (
        Icons.check_circle_outline,
        'Este recorrido ya estaba calificado.',
      ),
      FeedbackOutcome.invalidLocation => (
        Icons.wrong_location_outlined,
        'La ubicación ya no está en el mapa publicado. Puedes enviarlo sin ella.',
      ),
      FeedbackOutcome.rejected => (
        Icons.error_outline,
        'La clínica no pudo aceptar este envío.',
      ),
      _ => (
        Icons.schedule_send_outlined,
        'Lo guardamos en tu dispositivo y lo enviaremos cuando haya conexión.',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Text(text, textAlign: TextAlign.center),
        ),
        const SizedBox(height: 24),
        if (state.outcome == FeedbackOutcome.invalidLocation)
          FilledButton(
            onPressed: state.submitting ? null : form.sendWithoutLocation,
            child: const Text('Enviar sin ubicación'),
          ),
        TextButton(onPressed: onClose, child: const Text('Listo')),
      ],
    );
  }
}
