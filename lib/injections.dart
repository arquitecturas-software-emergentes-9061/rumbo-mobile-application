import 'package:get_it/get_it.dart';
import 'navigation/application/indoor_navigation_cubit.dart';
import 'navigation/domain/entities/indoor_navigation.dart';
import 'profiles/infrastructure/guest_route_preferences_store.dart';
import 'navigation/infrastructure/repositories/secure_navigation_checkpoint_store.dart';
import 'navigation/application/voice_guidance_service.dart';
import 'navigation/domain/repositories/indoor_navigation_repository.dart';
import 'navigation/domain/repositories/speech_engine.dart';
import 'navigation/infrastructure/data_sources/android_speech_engine.dart';
import 'navigation/infrastructure/repositories/indoor_navigation_http_repository.dart';
import 'navigation/infrastructure/data_sources/android_navigation_scan_service.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rumbo_mobile_application/navigation/application/ble_diagnostics_facade_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/repositories/ble_diagnostics_repository.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/ble_platform_data_provider.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/models/android_ble_session_configuration.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/permissions/android_ble_permission_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/permissions/ble_permission_service.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/repositories/ble_diagnostics_repository_impl.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/ble_diagnostics/bloc/ble_diagnostics_bloc.dart';
import 'package:rumbo_mobile_application/navigation/application/destination_search_facade_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/repositories/destination_repository.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/destination_data_source.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/destination_remote_data_source.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/data_sources/destination_sample_data_source.dart';
import 'package:rumbo_mobile_application/navigation/infrastructure/repositories/destination_repository_impl.dart';
import 'analytics/application/feedback_outbox.dart';
import 'analytics/application/navigation_session_recorder.dart';
import 'analytics/domain/feedback_repository.dart';
import 'analytics/infrastructure/feedback_http_repository.dart';
import 'analytics/infrastructure/secure_feedback_store.dart';
import 'communications/application/notification_center_cubit.dart';
import 'communications/domain/notification_repository.dart';
import 'communications/infrastructure/notification_http_repository.dart';
import 'iam/application/session_facade.dart';
import 'iam/application/password_recovery_service.dart';
import 'iam/domain/password_recovery_repository.dart';
import 'iam/infrastructure/password_recovery_repository_impl.dart';
import 'iam/application/authorized_client.dart';
import 'iam/domain/session_repository.dart';
import 'iam/infrastructure/auth_api.dart';
import 'iam/infrastructure/secure_session_storage.dart';
import 'iam/infrastructure/session_repository_impl.dart';
import 'iam/presentation/session_cubit.dart';
import 'planning/domain/published_model_repository.dart';
import 'navigation/domain/repositories/site_map_repository.dart';
import 'navigation/infrastructure/repositories/published_site_map_repository.dart';
import 'navigation/domain/repositories/signal_survey_repository.dart';
import 'navigation/infrastructure/repositories/signal_survey_http_repository.dart';
import 'planning/infrastructure/published_plan_preview.dart';
import 'planning/infrastructure/published_model_repository_impl.dart';
import 'planning/application/published_model_sync_service.dart';
import 'planning/presentation/published_model_sync_cubit.dart';
import 'profiles/infrastructure/profile_repository.dart';
import 'profiles/domain/photo_picker.dart';
import 'profiles/infrastructure/image_picker_photo_picker.dart';
import 'package:rumbo_mobile_application/shared/infrastructure/config/api_configuration.dart';

final serviceLocator = GetIt.instance;

Future<void> setupDependencies() async {
  serviceLocator.registerLazySingleton<PhotoPicker>(ImagePickerPhotoPicker.new);
  serviceLocator.registerLazySingleton<ApiConfiguration>(
    () => ApiConfiguration.fromEnvironment(),
  );
  serviceLocator.registerLazySingleton<http.Client>(() => http.Client());
  serviceLocator.registerLazySingleton<BlePlatformDataProvider>(
    () => const BlePlatformDataProvider(),
  );
  serviceLocator.registerLazySingleton<
    BleDiagnosticsRepository<AndroidBleSessionConfiguration>
  >(
    () => BleDiagnosticsRepositoryImpl(
      blePlatformDataProvider: serviceLocator<BlePlatformDataProvider>(),
    ),
  );
  serviceLocator.registerLazySingleton<BlePermissionService>(
    () => AndroidBlePermissionService(
      blePlatformDataProvider: serviceLocator<BlePlatformDataProvider>(),
    ),
  );
  serviceLocator.registerLazySingleton<
    BleDiagnosticsFacadeService<AndroidBleSessionConfiguration>
  >(
    () => BleDiagnosticsFacadeService(
      bleDiagnosticsRepository:
          serviceLocator<
            BleDiagnosticsRepository<AndroidBleSessionConfiguration>
          >(),
      blePermissionService: serviceLocator<BlePermissionService>(),
    ),
  );
  serviceLocator.registerFactory<BleDiagnosticsBloc>(
    () => BleDiagnosticsBloc(
      bleDiagnosticsFacadeService:
          serviceLocator<
            BleDiagnosticsFacadeService<AndroidBleSessionConfiguration>
          >(),
    ),
  );
  serviceLocator.registerLazySingleton<FlutterSecureStorage>(
    () => const FlutterSecureStorage(),
  );
  serviceLocator.registerLazySingleton<SecureSessionStorage>(
    () => SecureSessionStorage(serviceLocator()),
  );
  serviceLocator.registerLazySingleton<AuthApi>(
    () => AuthApi(serviceLocator(), serviceLocator()),
  );
  serviceLocator.registerLazySingleton<SessionRepository>(
    () => SessionRepositoryImpl(serviceLocator(), serviceLocator()),
  );
  serviceLocator.registerLazySingleton<PasswordRecoveryRepository>(
    () => PasswordRecoveryRepositoryImpl(serviceLocator<AuthApi>()),
  );
  serviceLocator.registerLazySingleton<PasswordRecoveryService>(
    () => PasswordRecoveryService(serviceLocator<PasswordRecoveryRepository>()),
  );
  serviceLocator.registerLazySingleton<SessionFacade>(() {
    final session = SessionFacade(serviceLocator());
    session.addListener(() {
      if (session.state is Unauthenticated || session.state is SessionExpired) {
        serviceLocator<PublishedModelSyncService>().clear();
        serviceLocator<NavigationSessionRecorder>().dismiss();
      } else if (session.state is Authenticated) {
        serviceLocator<FeedbackOutbox>().flush();
      }
    });
    return session;
  });
  serviceLocator.registerLazySingleton<AuthorizedClient>(
    () => AuthorizedClient(serviceLocator(), serviceLocator()),
  );
  serviceLocator.registerLazySingleton<IndoorNavigationRepository>(
    () => IndoorNavigationHttpRepository(
      serviceLocator<AuthorizedClient>(),
      serviceLocator<ApiConfiguration>(),
    ),
  );
  serviceLocator.registerLazySingleton<SignalSurveyRepository>(
    () => SignalSurveyHttpRepository(
      serviceLocator<AuthorizedClient>(),
      serviceLocator<ApiConfiguration>(),
    ),
  );
  serviceLocator.registerLazySingleton<IndoorNavigationCubit>(() {
    final navigation = IndoorNavigationCubit(
      serviceLocator<IndoorNavigationRepository>(),
      AndroidNavigationScanService(
        serviceLocator<BlePlatformDataProvider>(),
        serviceLocator<BlePermissionService>(),
      ),
      guestPreferences: () async {
        if (serviceLocator<SessionFacade>().state is! GuestSession) return null;
        final preference = await serviceLocator<ProfileRepository>()
            .preferences();
        return MobilityPreferences(
          accessibleOnly: preference.accessibleOnly,
          avoidStairs: preference.avoidStairs,
        );
      },
      checkpoints: SecureNavigationCheckpointStore(
        serviceLocator<FlutterSecureStorage>(),
      ),
    );
    serviceLocator<NavigationSessionRecorder>().attach(navigation);
    serviceLocator<VoiceGuidanceService>().attach(navigation);
    return navigation;
  });
  serviceLocator.registerLazySingleton<SpeechEngine>(AndroidSpeechEngine.new);
  serviceLocator.registerLazySingleton<ScreenReader>(AndroidScreenReader.new);
  serviceLocator.registerLazySingleton<VoiceGuidanceService>(() {
    final profiles = serviceLocator<ProfileRepository>();
    return VoiceGuidanceService(
      serviceLocator<SpeechEngine>(),
      serviceLocator<ScreenReader>(),
      loadPreference: () async => (await profiles.preferences()).voiceGuidance,
      preferenceChanges: profiles.savedPreferences.map(
        (preferences) => preferences.voiceGuidance,
      ),
      siteMaps: serviceLocator<SiteMapRepository>(),
    );
  });
  serviceLocator.registerLazySingleton<FeedbackRepository>(
    () => FeedbackHttpRepository(
      serviceLocator<AuthorizedClient>(),
      serviceLocator<ApiConfiguration>(),
    ),
  );
  serviceLocator.registerLazySingleton<FeedbackStore>(
    () => SecureFeedbackStore(serviceLocator<FlutterSecureStorage>()),
  );
  serviceLocator.registerLazySingleton<FeedbackOutbox>(
    () => FeedbackOutbox(
      serviceLocator<FeedbackRepository>(),
      serviceLocator<FeedbackStore>(),
      account: () => serviceLocator<SessionFacade>().userId,
    ),
  );
  serviceLocator.registerLazySingleton<NavigationSessionRecorder>(
    () => NavigationSessionRecorder(
      serviceLocator<FeedbackOutbox>(),
      account: () => serviceLocator<SessionFacade>().userId,
    ),
  );
  serviceLocator.registerLazySingleton<PublishedModelRepository>(
    () => PublishedModelRepositoryImpl(
      serviceLocator<AuthorizedClient>(),
      serviceLocator<ApiConfiguration>(),
    ),
  );
  serviceLocator.registerLazySingleton<PublishedModelSyncService>(
    () => PublishedModelSyncService(serviceLocator<PublishedModelRepository>()),
  );
  serviceLocator.registerLazySingleton<PublishedPlanPreview>(
    () => PublishedPlanPreview(
      serviceLocator<AuthorizedClient>(),
      serviceLocator<ApiConfiguration>(),
    ),
  );
  serviceLocator.registerLazySingleton<SiteMapRepository>(
    () =>
        PublishedSiteMapRepository(serviceLocator<PublishedModelSyncService>()),
  );
  serviceLocator.registerFactory<PublishedModelSyncCubit>(
    () => PublishedModelSyncCubit(serviceLocator<PublishedModelSyncService>()),
  );
  serviceLocator.registerLazySingleton<ProfileRepository>(
    () => ProfileRepository(
      serviceLocator<AuthorizedClient>(),
      serviceLocator(),
      guestStore: GuestRoutePreferencesStore(
        serviceLocator<FlutterSecureStorage>(),
      ),
      isGuest: () => serviceLocator<SessionFacade>().state is GuestSession,
    ),
  );
  serviceLocator.registerFactory<SessionCubit>(
    () => SessionCubit(serviceLocator()),
  );
  serviceLocator.registerLazySingleton<NotificationRepository>(
    () => NotificationHttpRepository(
      serviceLocator<AuthorizedClient>(),
      serviceLocator<ApiConfiguration>(),
    ),
  );
  serviceLocator.registerFactory<NotificationCenterCubit>(
    () => NotificationCenterCubit(serviceLocator<NotificationRepository>()),
  );

  _registerDestinationSearch();
}

void _registerDestinationSearch() {
  const useSample = bool.fromEnvironment('RUMBO_USE_SAMPLE_DIRECTORY');
  serviceLocator.registerLazySingleton<DestinationDataSource>(
    () => useSample
        ? const DestinationSampleDataSource()
        : DestinationRemoteDataSource(
            client: serviceLocator<AuthorizedClient>(),
            configuration: serviceLocator<ApiConfiguration>(),
          ),
  );
  serviceLocator.registerLazySingleton<DestinationRepository>(
    () => DestinationRepositoryImpl(serviceLocator<DestinationDataSource>()),
  );
  serviceLocator.registerLazySingleton<DestinationSearchFacadeService>(
    () => DestinationSearchFacadeService(
      repository: serviceLocator<DestinationRepository>(),
    ),
  );
}
