import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:rumbo_mobile_application/navigation/application/ble_diagnostics_facade_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/ble_observation.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/beacon_identifier.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/ble_scan_event.dart';
import 'package:rumbo_mobile_application/navigation/domain/services/rssi_window_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/models/android_ble_session_configuration.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_event.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_state.dart';

class BleDiagnosticsBloc
    extends Bloc<BleDiagnosticsEvent, BleDiagnosticsState> {
  BleDiagnosticsBloc({required this.bleDiagnosticsFacadeService})
    : super(const BleDiagnosticsState()) {
    on<BleDiagnosticsStarted>(_onRefreshed);
    on<BleDiagnosticsRefreshed>(_onRefreshed);
    on<BleDiscoveryRequested>(_onDiscoveryRequested);
    on<BleCaptureRequested>(_onCaptureRequested);
    on<BleScanStopRequested>(_onStopRequested);
    on<BleCsvExportRequested>(_onCsvExportRequested);
    on<BleSettingsRequested>(_onSettingsRequested);
    on<BlePlatformEventReceived>(_onPlatformEvent);
    on<BlePlatformErrorReceived>(_onPlatformError);
    _subscription = bleDiagnosticsFacadeService.events.listen(
      (event) => add(BlePlatformEventReceived(event)),
      onError: (Object error) => add(BlePlatformErrorReceived(error)),
    );
  }

  final BleDiagnosticsFacadeService<AndroidBleSessionConfiguration>
  bleDiagnosticsFacadeService;
  late final StreamSubscription<BleScanEvent> _subscription;
  final Map<Object, BleObservation> _latest = {};
  bool _starting = false;
  final _surveyFilter = RssiWindowService();
  Set<BeaconIdentifier>? _surveyInventory;
  DateTime? _surveyStartedAt;

  Future<bool> startReferenceAdvertiser(String beaconUuid) =>
      bleDiagnosticsFacadeService.startReferenceAdvertiser(beaconUuid);

  Future<void> stopReferenceAdvertiser() =>
      bleDiagnosticsFacadeService.stopReferenceAdvertiser();

  Future<void> _onRefreshed(
    BleDiagnosticsEvent event,
    Emitter<BleDiagnosticsState> emit,
  ) async {
    try {
      final snapshot = await bleDiagnosticsFacadeService.snapshot();
      if (emit.isDone || _starting) return;
      emit(
        state.copyWith(
          status: snapshot.status,
          message: snapshot.message,
          savedCount: snapshot.savedCount,
          filePath: snapshot.filePath,
        ),
      );
    } catch (error) {
      if (!emit.isDone) _showError(error, emit);
    }
  }

  Future<void> _onDiscoveryRequested(
    BleDiscoveryRequested event,
    Emitter<BleDiagnosticsState> emit,
  ) async {
    if (_starting || state.busy || state.isActive) return;
    _starting = true;
    _latest.clear();
    emit(
      state.copyWith(
        busy: true,
        status: 'starting',
        message: 'Solicitando acceso BLE...',
        observations: const [],
      ),
    );
    try {
      final granted = await bleDiagnosticsFacadeService.discover();
      if (emit.isDone) return;
      if (!granted) {
        emit(
          state.copyWith(
            busy: false,
            status: 'permissionsDenied',
            message:
                'Autoriza Bluetooth y ubicación precisa para detectar balizas.',
          ),
        );
        return;
      }
      emit(
        state.copyWith(
          busy: false,
          status: state.status == 'starting' ? 'discovering' : state.status,
        ),
      );
    } catch (error) {
      if (!emit.isDone) _showError(error, emit);
    } finally {
      _starting = false;
    }
  }

  Future<void> _onCaptureRequested(
    BleCaptureRequested event,
    Emitter<BleDiagnosticsState> emit,
  ) async {
    if (_starting || state.busy || state.isActive) return;
    _starting = true;
    _surveyFilter.clear();
    _surveyInventory = event.surveyInventory;
    _surveyStartedAt = DateTime.now().toUtc();
    emit(
      state.copyWith(
        busy: true,
        status: 'starting',
        message: 'Solicitando acceso BLE...',
        clearSurvey: true,
      ),
    );
    try {
      final granted = await bleDiagnosticsFacadeService.startCapture(
        event.configuration,
      );
      if (emit.isDone) return;
      if (!granted) {
        _surveyInventory = null;
        emit(
          state.copyWith(
            busy: false,
            status: 'permissionsDenied',
            message:
                'Autoriza Bluetooth y ubicación precisa para capturar RSSI.',
          ),
        );
        return;
      }
      emit(
        state.copyWith(
          busy: false,
          status: state.status == 'starting' ? 'scanning' : state.status,
        ),
      );
    } catch (error) {
      _surveyInventory = null;
      if (!emit.isDone) _showError(error, emit);
    } finally {
      _starting = false;
    }
  }

  Future<void> _onStopRequested(
    BleScanStopRequested event,
    Emitter<BleDiagnosticsState> emit,
  ) async {
    if (state.busy || _starting) return;
    emit(state.copyWith(busy: true));
    try {
      await bleDiagnosticsFacadeService.stop();
      final snapshot = await bleDiagnosticsFacadeService.snapshot();
      if (emit.isDone) return;
      final capturedAt = _surveyStartedAt;
      final survey = _surveyInventory == null || capturedAt == null
          ? null
          : (
              capturedAt: capturedAt,
              signals: _surveyFilter
                  .snapshot(DateTime.now())
                  .where((signal) => signal.filteredDeviation <= 6)
                  .toList(growable: false),
            );
      _surveyInventory = null;
      emit(
        state.copyWith(
          status: snapshot.status,
          message: snapshot.message,
          savedCount: snapshot.savedCount,
          filePath: snapshot.filePath,
          busy: false,
          survey: survey,
        ),
      );
    } catch (error) {
      if (!emit.isDone) _showError(error, emit);
    }
  }

  Future<void> _onSettingsRequested(
    BleSettingsRequested event,
    Emitter<BleDiagnosticsState> emit,
  ) async {
    try {
      await bleDiagnosticsFacadeService.openSettings();
    } catch (error) {
      if (!emit.isDone) _showError(error, emit);
    }
  }

  Future<void> _onCsvExportRequested(
    BleCsvExportRequested event,
    Emitter<BleDiagnosticsState> emit,
  ) async {
    if (state.busy || state.isActive) return;
    emit(state.copyWith(busy: true));
    try {
      final saved = await bleDiagnosticsFacadeService.exportCsv();
      if (!emit.isDone) {
        emit(
          state.copyWith(
            busy: false,
            message: saved ? 'CSV exportado.' : 'Exportación cancelada.',
          ),
        );
      }
    } catch (error) {
      if (!emit.isDone) _showError(error, emit);
    }
  }

  void _onPlatformEvent(
    BlePlatformEventReceived event,
    Emitter<BleDiagnosticsState> emit,
  ) {
    switch (event.event) {
      case BleObservationReceived(:final observation):
        final surveyInventory = _surveyInventory;
        if (surveyInventory != null &&
            _surveyStartedAt != null &&
            !observation.observedAt.isBefore(_surveyStartedAt!)) {
          _surveyFilter.add(observation, DateTime.now(), surveyInventory);
        }
        final identity = RssiWindowService.identity(
          observation.manufacturerData,
        );
        if (identity != null) {
          _latest.remove(observation.deviceId);
          _latest[identity] = observation;
        } else if (!_latest.entries.any(
          (entry) =>
              entry.key is BeaconIdentifier &&
              entry.value.deviceId == observation.deviceId,
        )) {
          _latest[observation.deviceId] = observation;
        }
        if (_latest.length > 100) {
          final otherDevices = _latest.entries.where(
            (entry) => entry.key is String,
          );
          final candidates = otherDevices.isEmpty
              ? _latest.entries
              : otherDevices;
          final oldest = candidates.reduce(
            (a, b) => a.value.observedAt.isBefore(b.value.observedAt) ? a : b,
          );
          _latest.remove(oldest.key);
        }
        final observations = _latest.values.toList()
          ..sort((a, b) => b.observedAt.compareTo(a.observedAt));
        emit(state.copyWith(observations: List.unmodifiable(observations)));
      case BleScanStatusChanged(:final status, :final message):
        final otherDevicesOnly =
            status == 'discoveryComplete' &&
            _latest.isNotEmpty &&
            !_latest.keys.any((key) => key is BeaconIdentifier);
        emit(
          state.copyWith(
            status: otherDevicesOnly ? 'noBeacons' : status,
            message: otherDevicesOnly
                ? 'Se detectaron dispositivos Bluetooth, pero ningún iBeacon.'
                : message,
            busy: false,
          ),
        );
      case BleSampleSaved(:final total):
        emit(state.copyWith(savedCount: total));
    }
  }

  void _onPlatformError(
    BlePlatformErrorReceived event,
    Emitter<BleDiagnosticsState> emit,
  ) => _showError(event.error, emit);

  void _showError(Object error, Emitter<BleDiagnosticsState> emit) {
    emit(state.copyWith(status: 'error', message: '$error', busy: false));
  }

  @override
  Future<void> close() async {
    // Closing diagnostics must leave the Android foreground capture running.
    await _subscription.cancel();
    await super.close();
  }
}
