import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:rumbo_mobile_application/shared/presentation/widgets/foundation_page.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const Expanded(
          child: FoundationPage(
            title: 'Bienvenido a Rumbo',
            description:
                'Elige a dónde quieres ir y sigue la ruta en el mapa o con la cámara.',
            icon: Icons.navigation_outlined,
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: () => context.go('/search'),
                icon: const Icon(Icons.search),
                label: const Text('Buscar destino'),
              ),
              OutlinedButton.icon(
                onPressed: () => context.push('/planning/maps'),
                icon: const Icon(Icons.map_outlined),
                label: const Text('Consultar mapas publicados'),
              ),
            ],
          ),
        ),
        if (kDebugMode &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android)
          ExpansionTile(
            title: const Text('Herramientas de diagnóstico'),
            children: [
              ListTile(
                onTap: () => context.push('/developer/ble'),
                leading: const Icon(Icons.bluetooth_searching),
                title: const Text('Diagnóstico BLE'),
              ),
              ListTile(
                onTap: () => context.push('/developer/ar'),
                leading: const Icon(Icons.view_in_ar),
                title: const Text('Diagnóstico AR'),
              ),
            ],
          ),
      ],
    );
  }
}
