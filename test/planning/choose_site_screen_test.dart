import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumbo_mobile_application/planning/domain/published_indoor_model.dart';
import 'package:rumbo_mobile_application/planning/presentation/choose_site_screen.dart';

void main() {
  const central = PublishedSite(id: 'central', name: 'Sede Central');
  const north = PublishedSite(id: 'north', name: 'Sede Norte');
  const south = PublishedSite(id: 'south', name: 'Sede Sur');

  testWidgets('selects the only site when choosing a clinic', (tester) async {
    PublishedSite? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: ChooseSiteScreen(
          load: () async => [
            (site: central, clinicId: 'sg', clinicName: 'San Gabriel'),
          ],
          onSelected: (site) => selected = site,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('San Gabriel'));
    expect(selected, central);
  });

  testWidgets('shows only sites from the chosen clinic', (tester) async {
    PublishedSite? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: ChooseSiteScreen(
          load: () async => [
            (site: central, clinicId: 'sg', clinicName: 'San Gabriel'),
            (site: north, clinicId: 'sg', clinicName: 'San Gabriel'),
            (site: south, clinicId: 'other', clinicName: 'Otra clínica'),
          ],
          onSelected: (site) => selected = site,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Norte');
    await tester.pumpAndSettle();
    expect(find.text('Otra clínica'), findsNothing);
    await tester.tap(find.text('San Gabriel'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(find.text('Sede Central'), findsOneWidget);
    expect(find.text('Sede Sur'), findsNothing);
    await tester.tap(find.text('Sede Norte'));
    expect(selected, north);
  });
}
