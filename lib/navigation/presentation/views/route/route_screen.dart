import 'package:flutter/material.dart';
import 'package:rumbo_mobile_application/injections.dart';
import 'package:rumbo_mobile_application/navigation/application/indoor_navigation_cubit.dart';
import 'indoor_navigation_view.dart';
import '../../../domain/repositories/site_map_repository.dart';
import '../../../domain/entities/destination.dart';
import '../../../../shared/presentation/utils/ui/theme.dart';

class RouteScreen extends StatelessWidget {
  const RouteScreen({this.destination, super.key});
  final Destination? destination;
  @override
  Widget build(BuildContext context) => Theme(
    data: RumboTheme.light,
    child: ColoredBox(
      color: RumboColors.background,
      child: IndoorNavigationView(
        navigation: serviceLocator<IndoorNavigationCubit>(),
        destination: destination,
        siteMaps: serviceLocator<SiteMapRepository>(),
      ),
    ),
  );
}
