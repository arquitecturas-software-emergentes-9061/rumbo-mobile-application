import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:rumbo_mobile_application/analytics/application/feedback_outbox.dart';
import 'package:rumbo_mobile_application/analytics/application/navigation_session_recorder.dart';
import 'package:rumbo_mobile_application/analytics/presentation/route_feedback_panel.dart';
import 'package:rumbo_mobile_application/injections.dart';
import 'package:rumbo_mobile_application/navigation/application/indoor_navigation_cubit.dart';
import 'package:rumbo_mobile_application/navigation/application/voice_guidance_service.dart';
import 'indoor_navigation_view.dart';
import '../../../domain/repositories/site_map_repository.dart';
import '../../../domain/entities/destination.dart';
import '../../../../shared/presentation/utils/ui/theme.dart';

class RouteScreen extends StatelessWidget {
  const RouteScreen({this.destination, this.guest = false, super.key});
  final Destination? destination;
  final bool guest;
  @override
  Widget build(BuildContext context) => Theme(
    data: RumboTheme.light,
    child: ColoredBox(
      color: RumboColors.background,
      child: SafeArea(
        bottom: false,
        child: IndoorNavigationView(
          navigation: serviceLocator<IndoorNavigationCubit>(),
          destination: destination,
          siteMaps: serviceLocator<SiteMapRepository>(),
          voice: serviceLocator<VoiceGuidanceService>(),
          feedback: guest
              ? null
              : (state) => RouteFeedbackPanel(
                  navigation: state,
                  recorder: serviceLocator<NavigationSessionRecorder>(),
                  outbox: serviceLocator<FeedbackOutbox>(),
                  onRate: (session) =>
                      context.push('/feedback/rating', extra: session),
                  onReport: (incident) =>
                      context.push('/feedback/incident', extra: incident),
                ),
        ),
      ),
    ),
  );
}
