import 'package:flutter/material.dart';
import '../../../infrastructure/data_sources/destination_remote_data_source.dart';
import '../../../infrastructure/repositories/destination_repository_impl.dart';
import '../../../../iam/application/authorized_client.dart';
import '../../../../shared/infrastructure/config/api_configuration.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:rumbo_mobile_application/injections.dart';
import 'package:rumbo_mobile_application/navigation/application/destination_search_facade_service.dart';
import 'package:rumbo_mobile_application/navigation/domain/entities/destination.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/search/bloc/destination_search_bloc.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/search/bloc/destination_search_event.dart';
import 'package:rumbo_mobile_application/navigation/presentation/views/search/bloc/destination_search_state.dart';
import 'package:rumbo_mobile_application/navigation/presentation/widgets/destination_tiles.dart';

class SearchScreen extends StatelessWidget {
  const SearchScreen({this.siteId, this.siteName, super.key});
  final String? siteId;
  final String? siteName;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => DestinationSearchBloc(
        facade: siteId == null
            ? serviceLocator<DestinationSearchFacadeService>()
            : DestinationSearchFacadeService(
                repository: DestinationRepositoryImpl(
                  DestinationRemoteDataSource(
                    client: serviceLocator<AuthorizedClient>(),
                    configuration: serviceLocator<ApiConfiguration>(),
                    path:
                        '/api/v1/navigation/sites/${Uri.encodeComponent(siteId!)}/destinations',
                  ),
                ),
              ),
      )..add(const DirectoryRequested()),
      child: _SearchView(siteName: siteName),
    );
  }
}

class _SearchView extends StatefulWidget {
  const _SearchView({this.siteName});
  final String? siteName;

  @override
  State<_SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<_SearchView> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _select(Destination destination) => context
      .read<DestinationSearchBloc>()
      .add(DestinationSelected(destination));

  @override
  Widget build(BuildContext context) {
    return BlocListener<DestinationSearchBloc, DestinationSearchState>(
      listenWhen: (previous, current) =>
          current.selection != null || current.selectionError != null,
      listener: (context, state) {
        final bloc = context.read<DestinationSearchBloc>();
        final destination = state.selection;
        final error = state.selectionError;
        if (destination != null) {
          context.push(
            '/search/destination/${destination.id}',
            extra: destination,
          );
        } else if (error != null) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(error)));
        }
        bloc.add(const SelectionHandled());
      },

      child: Scaffold(
        appBar: AppBar(title: const Text('Buscar')),
        body: SafeArea(
          top: false,
          child: BlocBuilder<DestinationSearchBloc, DestinationSearchState>(
            builder: (context, state) => ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                Text(
                  '¿A dónde vas?',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                if (widget.siteName case final siteName?)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.location_on_outlined),
                    title: Text(siteName),
                    trailing: const Icon(Icons.chevron_right),
                    subtitle: const Text('Cambiar sede'),
                    onTap: () => context.push('/choose-site'),
                  )
                else
                  const SizedBox(height: 16),
                ..._directory(context, state),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _directory(BuildContext context, DestinationSearchState state) {
    final bloc = context.read<DestinationSearchBloc>();
    final theme = Theme.of(context);
    if (state.status == DirectoryStatus.loading) {
      return const [
        LinearProgressIndicator(semanticsLabel: 'Cargando destinos'),
      ];
    }
    if (state.status == DirectoryStatus.failure) {
      return [
        const Text('No pudimos cargar los destinos de esta sede.'),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: () => bloc.add(const DirectoryRequested()),
            child: const Text('Reintentar'),
          ),
        ),
      ];
    }
    if (!state.isSearching && state.matches.isEmpty && state.recents.isEmpty) {
      return const [Text('Esta sede todavía no tiene destinos publicados.')];
    }
    final kinds = {...state.kindCounts.keys, ?state.kind};
    return [
      TextField(
        controller: _controller,
        textInputAction: TextInputAction.search,
        onChanged: (value) => bloc.add(QueryChanged(value)),
        onSubmitted: (value) => bloc.add(QueryChanged(value)),
        style: TextStyle(color: theme.colorScheme.onSurface),
        decoration: InputDecoration(
          labelText: 'Buscar destino',
          hintText: 'Ej. consultorio o especialidad',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (_, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: 'Borrar búsqueda',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _controller.clear();
                      bloc.add(const QueryChanged(''));
                    },
                  ),
          ),
          filled: true,
          fillColor: theme.colorScheme.surface,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      if (kinds.length > 1 || state.kind != null) ...[
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            ChoiceChip(
              label: const Text('Todos'),
              selected: state.kind == null,
              onSelected: (_) {
                if (state.kind case final kind?) {
                  bloc.add(CategoryToggled(kind));
                }
              },
            ),
            for (final kind in kinds)
              FilterChip(
                label: Text(kind.categoryLabel),
                selected: state.kind == kind,
                onSelected: (_) => bloc.add(CategoryToggled(kind)),
              ),
          ],
        ),
      ],
      if (!state.isSearching && state.recents.isNotEmpty) ...[
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Text('Recientes', style: theme.textTheme.titleMedium),
            ),
            TextButton(
              onPressed: () => bloc.add(const RecentsCleared()),
              child: const Text('Borrar historial'),
            ),
          ],
        ),
        for (final destination in state.recents)
          RecentDestinationTile(
            destination: destination,
            onTap: () => _select(destination),
          ),
      ],
      const SizedBox(height: 20),
      if (state.hasNoResults) ...[
        Text('No encontramos destinos', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
          'Prueba con otro nombre o revisa la categoría seleccionada.',
        ),
        if (state.suggestion case final suggestion?) ...[
          const SizedBox(height: 12),
          const Text('Quizá buscabas'),
          const SizedBox(height: 8),
          DestinationResultCard(
            destination: suggestion,
            onTap: () => _select(suggestion),
          ),
        ],
      ] else ...[
        Text(
          state.isSearching
              ? 'Resultados (${state.matches.length})'
              : 'Destinos de la sede',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final destination in state.matches) ...[
          DestinationResultCard(
            destination: destination,
            onTap: () => _select(destination),
          ),
          const SizedBox(height: 8),
        ],
      ],
    ];
  }
}
