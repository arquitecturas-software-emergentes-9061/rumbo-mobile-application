import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../injections.dart';
import '../../../../planning/application/published_model_sync_service.dart';
import '../../../../planning/domain/published_indoor_model.dart';
import '../../../domain/entities/beacon_identifier.dart';
import '../../../domain/repositories/indoor_navigation_repository.dart';
import '../../../domain/repositories/signal_survey_repository.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/rssi_window_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/models/android_ble_session_configuration.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_bloc.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_event.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_state.dart';

/// BLE diagnostics and published-node signal surveys for clinic administrators.
class BleDiagnosticsScreen extends StatefulWidget {
  const BleDiagnosticsScreen({super.key});

  @override
  State<BleDiagnosticsScreen> createState() => _BleDiagnosticsScreenState();
}

class _BleDiagnosticsScreenState extends State<BleDiagnosticsScreen>
    with WidgetsBindingObserver {
  late final BleDiagnosticsBloc _bloc;
  final _location = TextEditingController();
  final _condition = TextEditingController();
  final _serviceUuids = TextEditingController();
  final _advertiserUuid = TextEditingController();
  final Set<String> _selectedAddresses = {};
  String _beaconUuid = '';
  bool _showOtherDevices = false;
  bool _advertisingReference = false;
  bool _advertiserBusy = false;
  String _advertiserMessage = '';
  List<PublishedSite> _sites = const [];
  Set<BeaconIdentifier> _inventory = const {};
  Set<String> _measuredNodes = {};
  bool _historyUnavailable = false;
  Map<BeaconIdentifier, String> _beaconNames = const {};
  PublishedIndoorModel? _model;
  String? _siteId, _floorId, _nodeId, _surveyMessage;
  bool _surveyLoading = false, _savingSurvey = false;
  ({String site, String version, String floor, String node})? _captureTarget;

  @override
  void initState() {
    super.initState();
    _bloc = context.read<BleDiagnosticsBloc>();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadSites());
  }

  Future<void> _loadSites() async {
    setState(() => _surveyLoading = true);
    try {
      final sites = await serviceLocator<PublishedModelSyncService>()
          .listSites();
      if (mounted) {
        setState(() {
          _sites = sites;
          _surveyMessage = sites.isEmpty
              ? 'No tienes sedes con planos publicados.'
              : null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _surveyMessage = 'No se pudieron cargar las sedes. Reintenta.',
        );
      }
    } finally {
      if (mounted) setState(() => _surveyLoading = false);
    }
  }

  Future<void> _selectSite(String site) async {
    setState(() {
      _siteId = site;
      _floorId = _nodeId = _surveyMessage = null;
      _model = null;
      _captureTarget = null;
      _inventory = const {};
      _beaconNames = const {};
      _measuredNodes = {};
      _historyUnavailable = false;
      _surveyLoading = true;
    });
    unawaited(_loadBeaconNames(site));
    try {
      final model = await serviceLocator<PublishedModelSyncService>()
          .synchronize(site);
      final inventory = await serviceLocator<IndoorNavigationRepository>()
          .beacons(site);
      if (mounted) {
        setState(() {
          _model = model;
          _inventory = inventory;
          if (inventory.length < 2) {
            _surveyMessage =
                'Revisa Web → Balizas. Esta sede necesita dos iBeacon activos en el piso publicado.';
          }
        });
        await _loadMeasuredNodes(model);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _surveyMessage =
              'No se pudo cargar el plano o su inventario. Reintenta.',
        );
      }
    } finally {
      if (mounted) setState(() => _surveyLoading = false);
    }
  }

  Future<void> _loadMeasuredNodes(PublishedIndoorModel model) async {
    try {
      final nodes = await serviceLocator<SignalSurveyRepository>()
          .measuredNodes(model.siteId, model.versionId);
      if (mounted && identical(_model, model)) {
        setState(() => _measuredNodes = nodes);
      }
    } catch (_) {
      if (mounted && identical(_model, model)) {
        setState(() => _historyUnavailable = true);
      }
    }
  }

  Future<void> _loadBeaconNames(String site) async {
    try {
      final names = await serviceLocator<IndoorNavigationRepository>()
          .beaconNames(site);
      if (mounted && _siteId == site) setState(() => _beaconNames = names);
    } on Exception {
      // The iBeacon identity remains available without access to Planning.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<BleDiagnosticsBloc>().add(const BleDiagnosticsRefreshed());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_advertisingReference) {
      unawaited(_bloc.stopReferenceAdvertiser().catchError((_) {}));
    }
    _location.dispose();
    _condition.dispose();
    _serviceUuids.dispose();
    _advertiserUuid.dispose();
    super.dispose();
  }

  void _startCapture({bool forSurvey = false}) {
    try {
      final addresses = forSurvey
          ? _bloc.state.observations
                .where(
                  (observation) => _inventory.contains(
                    RssiWindowService.identity(observation.manufacturerData),
                  ),
                )
                .map((observation) => observation.deviceId)
                .toSet()
          : _selectedAddresses;
      if (forSurvey) {
        final detected = _bloc.state.observations
            .map(
              (observation) =>
                  RssiWindowService.identity(observation.manufacturerData),
            )
            .toSet()
            .intersection(_inventory);
        if (detected.length < 2) {
          throw const FormatException(
            'Pulsa Descubrir con al menos dos balizas registradas emitiendo.',
          );
        }
      }
      final config = AndroidBleSessionConfiguration(
        referenceLocation: forSurvey ? _nodeId! : _location.text,
        condition: forSurvey ? 'quieto' : _condition.text,
        deviceAddresses: addresses,
        serviceUuids: forSurvey ? const [] : _serviceUuids.text.split(','),
      );
      setState(() {
        _surveyMessage = null;
        _captureTarget = forSurvey
            ? (
                site: _model!.siteId,
                version: _model!.versionId,
                floor: _floorId!,
                node: _nodeId!,
              )
            : null;
      });
      _bloc.add(
        BleCaptureRequested(
          config,
          surveyInventory: forSurvey ? _inventory : null,
        ),
      );
    } on FormatException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _saveSurvey(CapturedSignals capture) async {
    final target = _captureTarget;
    if (target == null || _savingSurvey) return;
    setState(() => _savingSurvey = true);
    try {
      await serviceLocator<SignalSurveyRepository>().register(
        siteId: target.site,
        modelVersionId: target.version,
        floorId: target.floor,
        nodeId: target.node,
        capturedAt: capture.capturedAt,
        signals: capture.signals,
      );
      if (mounted) {
        setState(() {
          _captureTarget = null;
          _measuredNodes.add(target.node);
          _surveyMessage = _measuredNodes.length < 2
              ? 'Medición guardada. Ve a otro punto del plano y repite la captura.'
              : 'Medición guardada. Ya puedes probar la detección automática desde una ruta.';
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _surveyMessage = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _surveyMessage =
              'No se pudo conectar para guardar. Puedes reintentar.',
        );
      }
    } finally {
      if (mounted) setState(() => _savingSurvey = false);
    }
  }

  List<Widget> _surveyControls(BleDiagnosticsState state) {
    final model = _model;
    final nodes =
        model?.nodes.where((node) => node.floorId == _floorId) ??
        const <PublishedNode>[];
    final names = {
      for (final destination
          in model?.destinations ?? const <PublishedDestination>[])
        destination.nodeId: destination.name,
    };
    final locked =
        state.isActive || state.busy || _surveyLoading || _savingSurvey;
    final capture = state.survey;
    final detected = state.observations
        .map(
          (observation) =>
              RssiWindowService.identity(observation.manufacturerData),
        )
        .toSet()
        .intersection(_inventory)
        .length;
    return [
      Text(
        '1. Verifica la sede y sus balizas',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      const Text(
        'Primero registra las balizas en Web. Después usa este teléfono para medir su señal desde puntos conocidos del plano.',
      ),
      const SizedBox(height: 8),
      DropdownButton<String>(
        value: _siteId,
        isExpanded: true,
        hint: const Text('Selecciona la sede'),
        items: [
          for (final site in _sites)
            DropdownMenuItem(value: site.id, child: Text(site.name)),
        ],
        onChanged: locked
            ? null
            : (site) {
                if (site != null) unawaited(_selectSite(site));
              },
      ),
      if (_sites.isEmpty && !_surveyLoading)
        TextButton(onPressed: _loadSites, child: const Text('Recargar sedes')),
      if (_siteId case final site?)
        TextButton(
          onPressed: locked ? null : () => unawaited(_selectSite(site)),
          child: const Text('Actualizar plano e inventario'),
        ),
      if (model != null && _inventory.length >= 2) ...[
        Text('${_inventory.length} balizas activas en la sede'),
        if (_historyUnavailable)
          const Text('No pudimos consultar las mediciones anteriores.')
        else
          Text('${_measuredNodes.length} puntos medidos · mínimo 2'),
        const SizedBox(height: 16),
        Text(
          '2. Mide la señal en un punto',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Text(
          'Párate en el punto que selecciones, busca al menos dos balizas de la sede y deja quieto el teléfono mientras mide.',
        ),
        DropdownButton<String>(
          value: _floorId,
          isExpanded: true,
          hint: const Text('Selecciona el piso'),
          items: [
            for (final plan in model.plans)
              DropdownMenuItem(value: plan.floorId, child: Text(plan.name)),
          ],
          onChanged: locked
              ? null
              : (floor) => setState(() {
                  _floorId = floor;
                  _nodeId = null;
                  _captureTarget = null;
                }),
        ),
        DropdownButton<String>(
          value: _nodeId,
          isExpanded: true,
          hint: const Text('Selecciona tu punto en el plano'),
          items: [
            for (final node in nodes)
              DropdownMenuItem(
                value: node.id,
                child: Text(
                  '${names[node.id] ?? node.type} · ${node.x.toStringAsFixed(1)}, ${node.y.toStringAsFixed(1)}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: locked
              ? null
              : (node) => setState(() {
                  _nodeId = node;
                  _captureTarget = null;
                }),
        ),
        if (_nodeId != null && _captureTarget == null && !state.isActive)
          OutlinedButton.icon(
            onPressed: locked
                ? null
                : () => _bloc.add(const BleDiscoveryRequested()),
            icon: const Icon(Icons.bluetooth_searching),
            label: Text(
              detected < 2
                  ? 'Buscar balizas de esta sede'
                  : 'Volver a buscar balizas',
            ),
          ),
        if (_nodeId != null &&
            _captureTarget == null &&
            !state.isActive &&
            detected >= 2)
          FilledButton.icon(
            onPressed: locked ? null : () => _startCapture(forSurvey: true),
            icon: const Icon(Icons.sensors),
            label: const Text('Empezar a medir'),
          ),
        if (_nodeId != null && _captureTarget == null && state.status != 'idle')
          Text(
            '$detected balizas de la sede detectadas · ${_statusLabel(state.status)}',
          ),
        if (state.isActive && _captureTarget != null)
          OutlinedButton.icon(
            onPressed: state.busy
                ? null
                : () => _bloc.add(const BleScanStopRequested()),
            icon: const Icon(Icons.stop),
            label: const Text('Terminar y revisar'),
          ),
        if (state.message.isNotEmpty && _nodeId != null) Text(state.message),
        if (state.status == 'permissionsDenied')
          TextButton(
            onPressed: () => _bloc.add(const BleSettingsRequested()),
            child: const Text('Abrir ajustes de la app'),
          ),
      ],
      if (_captureTarget != null && capture != null) ...[
        Text(
          '${capture.signals.length} balizas con lecturas estables. Se necesitan al menos dos.',
        ),
        FilledButton.icon(
          onPressed: locked || capture.signals.length < 2
              ? null
              : () => _saveSurvey(capture),
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('Guardar medición'),
        ),
      ],
      if (_captureTarget != null &&
          !locked &&
          (capture == null || capture.signals.length < 2))
        TextButton(
          onPressed: () => setState(() => _captureTarget = null),
          child: const Text('Repetir medición'),
        ),
      if (_surveyLoading || _savingSurvey) const LinearProgressIndicator(),
      if (_surveyMessage case final message?)
        Semantics(liveRegion: true, child: Text(message)),
      if (_model != null && _inventory.length >= 2) ...[
        const SizedBox(height: 16),
        Text(
          '3. Prueba la ubicación automática',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Text(
          'Cuando guardes dos puntos distintos, inicia una ruta desde uno de ellos. Verifica que aparezca «Ubicación detectada».',
        ),
      ],
      const Divider(height: 28),
    ];
  }

  Future<void> _toggleReferenceAdvertiser() async {
    if (_advertiserBusy) return;
    setState(() {
      _advertiserBusy = true;
      _advertiserMessage = '';
    });
    try {
      if (_advertisingReference) {
        await _bloc.stopReferenceAdvertiser();
        if (mounted) {
          setState(() {
            _advertisingReference = false;
            _advertiserMessage =
                'Este teléfono dejó de emitir la señal de prueba.';
          });
        }
      } else {
        final uuid = _advertiserUuid.text.trim();
        if (!RegExp(
          r'^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$',
        ).hasMatch(uuid)) {
          throw const FormatException(
            'Escribe el UUID completo de la baliza de prueba.',
          );
        }
        final started = await _bloc.startReferenceAdvertiser(uuid);
        if (!started) {
          throw StateError(
            'Concede el permiso Dispositivos cercanos en Android 12 o posterior.',
          );
        }
        if (mounted) {
          setState(() {
            _advertisingReference = true;
            _advertiserMessage =
                'Señal de prueba activa. En el otro teléfono busca el UUID configurado, Major 1 y Minor 1.';
          });
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _advertiserMessage = switch (error) {
            FormatException() => error.message,
            StateError() => error.message,
            _ =>
              'No pudimos emitir la señal. Comprueba el Bluetooth y los permisos de dispositivos cercanos.',
          };
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _advertiserBusy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Calibrar ubicación')),
      body: BlocBuilder<BleDiagnosticsBloc, BleDiagnosticsState>(
        builder: (context, state) {
          final bloc = _bloc;
          final discovered = state.observations
              .map(
                (observation) => (
                  observation: observation,
                  beacon: RssiWindowService.identity(
                    observation.manufacturerData,
                  ),
                ),
              )
              .toList();
          final beacons = discovered
              .where(
                (entry) =>
                    entry.beacon != null &&
                    entry.beacon!.uuid
                        .replaceAll('-', '')
                        .startsWith(_beaconUuid),
              )
              .toList();
          final otherDevices = discovered
              .where((entry) => entry.beacon == null)
              .toList();
          final showOthers = _showOtherDevices && _beaconUuid.isEmpty;
          return SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ..._surveyControls(state),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Herramientas de diagnóstico BLE'),
                  subtitle: const Text(
                    'Identificar balizas, revisar lecturas y exportar CSV',
                  ),
                  children: [
                    const Text(
                      'Busca balizas cercanas para verificar qué señal recibe este teléfono. Si necesitas compartir lecturas, regístralas y exporta el CSV.',
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _location,
                      enabled: !state.isActive,
                      decoration: const InputDecoration(
                        labelText: 'Ubicación de referencia',
                        hintText: 'Ej. Piso 1, recepción, punto A',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _condition,
                      enabled: !state.isActive,
                      decoration: const InputDecoration(
                        labelText: 'Condición de recorrido',
                        hintText: 'Ej. quieta, caminando, puerta abierta',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _serviceUuids,
                      enabled: !state.isActive,
                      decoration: const InputDecoration(
                        labelText: 'UUID de servicio BLE (opcional)',
                        hintText: 'Separar varios UUID con comas',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: state.busy || state.isActive
                              ? null
                              : () => bloc.add(const BleDiscoveryRequested()),
                          icon: const Icon(Icons.bluetooth_searching),
                          label: const Text('Descubrir 10 s'),
                        ),
                        FilledButton.icon(
                          onPressed: state.busy || state.isActive
                              ? null
                              : () => _startCapture(),
                          icon: const Icon(Icons.fiber_manual_record),
                          label: const Text('Registrar lecturas para CSV'),
                        ),
                        if (state.isActive)
                          OutlinedButton.icon(
                            onPressed: state.busy
                                ? null
                                : () => bloc.add(const BleScanStopRequested()),
                            icon: const Icon(Icons.stop),
                            label: const Text('Detener'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text('Estado: ${_statusLabel(state.status)}'),
                    if (state.message.isNotEmpty) Text(state.message),
                    if (state.status == 'permissionsDenied')
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () =>
                              bloc.add(const BleSettingsRequested()),
                          child: const Text('Abrir ajustes de la app'),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text('Lecturas registradas para CSV: ${state.savedCount}'),
                    if (state.filePath.isNotEmpty)
                      SelectableText('CSV privado: ${state.filePath}'),
                    if (state.savedCount > 0)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: state.busy || state.isActive
                              ? null
                              : () => bloc.add(const BleCsvExportRequested()),
                          icon: const Icon(Icons.save_alt),
                          label: const Text('Exportar CSV RSSI'),
                        ),
                      ),
                    const SizedBox(height: 16),
                    TextField(
                      enabled: !state.isActive,
                      autocorrect: false,
                      onChanged: (value) => setState(() {
                        _beaconUuid = value.trim().toLowerCase().replaceAll(
                          '-',
                          '',
                        );
                        _selectedAddresses.clear();
                      }),
                      decoration: const InputDecoration(
                        labelText: 'Filtrar por UUID de iBeacon',
                        hintText:
                            'Pega el UUID completo o sus primeros caracteres',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Balizas iBeacon (${beacons.length})',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Text(
                      'Compara UUID, Major y Minor con la etiqueta o la configuración de la baliza.',
                    ),
                    if (beacons.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(switch (state.status) {
                          'starting' || 'discovering' => 'Buscando iBeacons…',
                          'noDevices' => 'No se detectaron dispositivos BLE.',
                          'bluetoothOff' ||
                          'permissionsDenied' ||
                          'locationOff' => _statusLabel(state.status),
                          'noBeacons' => state.message,
                          'discoveryComplete'
                              when otherDevices.isNotEmpty &&
                                  otherDevices.length == discovered.length =>
                            'Se detectaron dispositivos Bluetooth, pero ningún iBeacon.',
                          _ when _beaconUuid.isNotEmpty =>
                            'Ningún iBeacon coincide con ese UUID.',
                          _ => 'Pulsa Descubrir para buscar iBeacons cercanos.',
                        }),
                      ),
                    if (_beaconUuid.isEmpty && otherDevices.isNotEmpty)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Mostrar otros dispositivos BLE (${otherDevices.length})',
                        ),
                        value: _showOtherDevices,
                        onChanged: state.isActive
                            ? null
                            : (show) => setState(() {
                                _showOtherDevices = show;
                                if (!show) {
                                  _selectedAddresses.removeAll(
                                    otherDevices.map(
                                      (entry) => entry.observation.deviceId,
                                    ),
                                  );
                                }
                              }),
                      ),
                    ...[
                      ...beacons,
                      if (showOthers) ...otherDevices,
                    ].take(40).map((entry) {
                      final (observation: observation, beacon: beacon) = entry;
                      final advertisedName = observation.name.trim();
                      final beaconLabel = beacon == null
                          ? null
                          : 'iBeacon · UUID …${beacon.uuid.substring(32)} · Major ${beacon.major} · Minor ${beacon.minor}';
                      final beaconName = _beaconNames[beacon];
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _selectedAddresses.contains(
                          observation.deviceId,
                        ),
                        onChanged: state.isActive
                            ? null
                            : (selected) {
                                setState(() {
                                  if (selected == true) {
                                    _selectedAddresses.add(
                                      observation.deviceId,
                                    );
                                  } else {
                                    _selectedAddresses.remove(
                                      observation.deviceId,
                                    );
                                  }
                                });
                              },
                        title: Text(
                          beaconName ??
                              beaconLabel ??
                              (advertisedName.isNotEmpty
                                  ? advertisedName
                                  : 'Dispositivo BLE sin nombre'),
                        ),
                        subtitle: Text(
                          [
                            if (beaconName != null) beaconLabel!,
                            if (beacon != null) 'UUID ${beacon.uuid}',
                            'MAC ${observation.deviceId} · ${observation.rssi} dBm',
                          ].join('\n'),
                        ),
                      );
                    }),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Simular una baliza con este teléfono'),
                      subtitle: Text(
                        _advertisingReference
                            ? 'Señal de prueba activa'
                            : 'Prueba técnica con dos teléfonos',
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: 4),
                              const Text(
                                'Este teléfono enviará una señal iBeacon con el UUID que escribas, Major 1 y Minor 1. Usa otro teléfono para buscarla. Si ya tienes balizas emitiendo, puedes medirlas directamente desde Calibrar ubicación.',
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _advertiserUuid,
                                enabled:
                                    !_advertisingReference && !_advertiserBusy,
                                decoration: const InputDecoration(
                                  labelText: 'UUID de la baliza de prueba',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed:
                                    _advertiserBusy ||
                                        (state.isActive &&
                                            !_advertisingReference)
                                    ? null
                                    : _toggleReferenceAdvertiser,
                                icon: Icon(
                                  _advertisingReference
                                      ? Icons.stop
                                      : Icons.bluetooth,
                                ),
                                label: Text(
                                  _advertisingReference
                                      ? 'Detener señal de prueba'
                                      : 'Emitir señal de prueba',
                                ),
                              ),
                              if (_advertiserMessage.isNotEmpty)
                                Semantics(
                                  liveRegion: true,
                                  child: Text(_advertiserMessage),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _statusLabel(String status) => switch (status) {
    'idle' => 'Inactivo',
    'starting' => 'Iniciando',
    'discovering' => 'Descubriendo dispositivos',
    'scanning' => 'Escaneando',
    'paused' => 'Pausa del ciclo',
    'empty' => 'Sin balizas en esta ventana',
    'noDevices' => 'No se detectaron dispositivos BLE',
    'noBeacons' => 'Sin iBeacons',
    'discoveryComplete' => 'Descubrimiento finalizado',
    'bluetoothOff' => 'Bluetooth apagado',
    'permissionsDenied' => 'Permisos denegados',
    'locationOff' => 'Ubicación del dispositivo apagada',
    'unsupported' => 'BLE no disponible',
    'error' => 'Error',
    _ => status,
  };
}
