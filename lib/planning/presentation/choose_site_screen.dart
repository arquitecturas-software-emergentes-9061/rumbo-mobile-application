import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../domain/published_indoor_model.dart';

typedef VisitorSite = ({
  PublishedSite site,
  String clinicId,
  String clinicName,
});

class ChooseSiteScreen extends StatefulWidget {
  const ChooseSiteScreen({
    required this.load,
    required this.onSelected,
    super.key,
  });

  final Future<List<VisitorSite>> Function() load;
  final ValueChanged<PublishedSite> onSelected;

  @override
  State<ChooseSiteScreen> createState() => _ChooseSiteScreenState();
}

class _ChooseSiteScreenState extends State<ChooseSiteScreen> {
  late Future<List<VisitorSite>> _sites = widget.load();
  String _query = '';
  String? _clinicId;
  String? _message;

  Future<void> _scan(List<VisitorSite> sites) async {
    final id = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _SiteScanner()));
    if (!mounted || id == null) return;
    final match = sites.where((item) => item.site.id == id).firstOrNull;
    if (match != null) {
      widget.onSelected(match.site);
    } else {
      setState(
        () => _message = 'El código no corresponde a una sede disponible.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_clinicId == null ? 'Elige una clínica' : 'Elige una sede'),
    ),
    body: SafeArea(
      child: FutureBuilder<List<VisitorSite>>(
        future: _sites,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No pudimos cargar las sedes.'),
                  TextButton(
                    onPressed: () => setState(() => _sites = widget.load()),
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            );
          }
          final sites = snapshot.data ?? [];
          final clinics = {
            for (final item in sites) item.clinicId: item.clinicName,
          };
          final query = _query.trim().toLowerCase();
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_clinicId == null) ...[
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: 'Buscar por clínica o sede',
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
                OutlinedButton.icon(
                  onPressed: sites.isEmpty ? null : () => _scan(sites),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Escanear QR de recepción'),
                ),
                if (_message != null) Text(_message!),
                if (sites.isEmpty)
                  const Text('Todavía no hay sedes disponibles.'),
                for (final clinic in clinics.entries)
                  if (clinic.value.toLowerCase().contains(query) ||
                      sites.any(
                        (item) =>
                            item.clinicId == clinic.key &&
                            item.site.name.toLowerCase().contains(query),
                      ))
                    ListTile(
                      title: Text(clinic.value),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        final options = sites.where(
                          (item) => item.clinicId == clinic.key,
                        );
                        if (options.length == 1) {
                          widget.onSelected(options.single.site);
                        } else {
                          setState(() => _clinicId = clinic.key);
                        }
                      },
                    ),
              ] else ...[
                TextButton(
                  onPressed: () => setState(() => _clinicId = null),
                  child: const Text('Cambiar clínica'),
                ),
                for (final item in sites.where(
                  (item) => item.clinicId == _clinicId,
                ))
                  ListTile(
                    leading: const Icon(Icons.location_on_outlined),
                    title: Text(item.site.name),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => widget.onSelected(item.site),
                  ),
              ],
            ],
          );
        },
      ),
    ),
  );
}

class _SiteScanner extends StatefulWidget {
  const _SiteScanner();

  @override
  State<_SiteScanner> createState() => _SiteScannerState();
}

class _SiteScannerState extends State<_SiteScanner> {
  final _controller = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool _done = false;
  bool _invalid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Escanear QR de recepción')),
    body: Column(
      children: [
        Expanded(
          child: MobileScanner(
            controller: _controller,
            errorBuilder: (context, error) => const Center(
              child: Text(
                'No se pudo abrir la cámara. Puedes buscar la sede por nombre.',
              ),
            ),
            onDetect: (capture) {
              if (_done || !mounted) return;
              for (final barcode in capture.barcodes) {
                final uri = Uri.tryParse(barcode.rawValue ?? '');
                if (uri?.scheme != 'rumbo' ||
                    uri?.host != 'site' ||
                    uri?.pathSegments.length != 1) {
                  continue;
                }
                _done = true;
                Navigator.of(context).pop(uri!.pathSegments.single);
                return;
              }
              if (!_invalid) setState(() => _invalid = true);
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _invalid
                  ? 'Este código no es un QR de sede de Rumbo.'
                  : 'Apunta la cámara al QR de recepción.',
            ),
          ),
        ),
      ],
    ),
  );
}
