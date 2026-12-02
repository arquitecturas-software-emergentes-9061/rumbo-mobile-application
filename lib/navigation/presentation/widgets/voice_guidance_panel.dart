import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../application/voice_guidance_service.dart';
import '../../domain/repositories/speech_engine.dart';

/// Accessible instructions and voice availability during the trip.
class VoiceGuidancePanel extends StatelessWidget {
  const VoiceGuidancePanel({required this.voice, super.key});

  final VoiceGuidanceService voice;

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<VoiceGuidanceService, VoiceGuidanceState>(
    bloc: voice,
    builder: (context, state) {
      if (state.availability == SpeechAvailability.unsupported) {
        return const SizedBox.shrink();
      }
      final problem = switch (state.availability) {
        SpeechAvailability.noEngine =>
          'Este teléfono no tiene un motor de voz disponible.',
        SpeechAvailability.noLanguage =>
          'No hay una voz en español instalada en este teléfono.',
        SpeechAvailability.failed => 'La voz dejó de responder.',
        _ => null,
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.preferenceFailed && state.choice == null)
            const Text(
              'No se pudo leer tu preferencia de voz. Puedes revisarla en Perfil.',
              textAlign: TextAlign.center,
            ),
          if (state.enabled && state.screenReader) ...[
            const Text(
              'La guía por voz calla mientras usas el lector de pantalla.',
              textAlign: TextAlign.center,
            ),
            // Turns and floors are not in the message of the screen.
            if (state.instruction case final text?)
              Semantics(
                liveRegion: true,
                child: Text(text, textAlign: TextAlign.center),
              ),
          ] else if (state.enabled && problem != null) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                '$problem Sigue las indicaciones en pantalla.',
                textAlign: TextAlign.center,
              ),
            ),
            TextButton(
              onPressed: voice.retry,
              child: const Text('Reintentar voz'),
            ),
          ],
        ],
      );
    },
  );
}
