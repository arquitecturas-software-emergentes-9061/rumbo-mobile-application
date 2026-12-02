import 'package:flutter/material.dart';

class RoutePreferenceControls extends StatelessWidget {
  const RoutePreferenceControls({
    required this.avoidStairs,
    required this.voiceGuidance,
    this.onAvoidStairsChanged,
    this.onVoiceGuidanceChanged,
    super.key,
  });

  final bool avoidStairs;
  final bool voiceGuidance;
  final ValueChanged<bool>? onAvoidStairsChanged;
  final ValueChanged<bool>? onVoiceGuidanceChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Preferencias de ruta',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        SwitchListTile(
          title: const Text('Evitar escaleras'),
          subtitle: const Text(
            'En la próxima ruta, usa ascensores o rampas cuando estén disponibles.',
          ),
          value: avoidStairs,
          onChanged: onAvoidStairsChanged,
        ),
        SwitchListTile(
          title: const Text('Indicaciones por voz'),
          subtitle: const Text('Escucha las indicaciones paso a paso.'),
          value: voiceGuidance,
          onChanged: onVoiceGuidanceChanged,
        ),
      ],
    );
  }
}
