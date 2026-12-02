import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:rumbo_mobile_application/shared/presentation/widgets/foundation_page.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({this.showSurveyTools = false, this.siteName, super.key});

  final String? siteName;

  final bool showSurveyTools;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        SafeArea(
          bottom: false,
          child: ListTile(
            leading: const Icon(Icons.location_on_outlined),
            title: Text(siteName ?? 'Elige dónde vas a navegar'),
            trailing: const Icon(Icons.chevron_right),
            subtitle: siteName == null ? null : const Text('Cambiar sede'),
            onTap: () => context.push('/choose-site'),
          ),
        ),
        const FoundationPage(
          title: 'Bienvenido a Rumbo',
          description:
              'Elige a dónde quieres ir y sigue la ruta en el mapa o con la cámara.',
          icon: Icons.navigation_outlined,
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
        if ((kDebugMode || showSurveyTools) &&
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
            ],
          ),
      ],
    );
  }
}
