import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'app/auth_state.dart';
import 'app/di.dart';
import 'app/router.dart';
import 'core/database/app_database.dart';
import 'features/auth/presentation/bloc/login_bloc.dart';
import 'features/sync/data/work_order_local_store.dart';
import 'features/sync/domain/sync_repository.dart';
import 'features/sync/presentation/cubit/work_order_list_cubit.dart';
import 'features/sync/presentation/bloc/sync_event.dart';
import 'features/sync/presentation/bloc/sync_state.dart';
import 'features/sync/presentation/bloc/sync_status_bloc.dart';
import 'features/sync/presentation/bloc/sync_status_text.dart';
import 'features/sync/presentation/widgets/work_order_form_sheet.dart';

void main() {
  setupDi();
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final AuthState _authState = getIt<AuthState>();
  late final GoRouter _router = createAppRouter(
    authState: _authState,
    createLoginBloc: () => getIt<LoginBloc>(param1: _authState),
    home: MyHomePage(
      title: 'Field Sync Home Page',
      localStore: getIt<WorkOrderLocalStore>(),
    ),
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Field Sync',
      theme: ThemeData(colorScheme: .fromSeed(seedColor: Colors.deepPurple)),
      routerConfig: _router,
    );
  }
}

class MyHomePage extends StatelessWidget {
  const MyHomePage({super.key, required this.title, required this.localStore});

  final String title;
  final WorkOrderLocalStore localStore;

  Future<void> _openCreateForm(BuildContext context) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => WorkOrderFormSheet(
        isEdit: false,
        onSubmit: (data) => localStore.createOffline(
          title: data.title,
          notes: data.notes,
          status: data.status,
        ),
      ),
    );
  }

  Future<void> _openEditForm(BuildContext context, WorkOrder item) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => WorkOrderFormSheet(
        isEdit: true,
        initialTitle: item.title,
        initialNotes: item.notes,
        initialStatus: item.status,
        onSubmit: (data) => localStore.updateOffline(
          id: item.id,
          title: data.title,
          notes: data.notes,
          status: data.status,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text(title),
      ),
      body: MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (context) =>
                SyncStatusBloc(repository: getIt<SyncRepository>())
                  ..add(const WatchStarted()),
          ),
          BlocProvider(create: (context) => WorkOrderListCubit(localStore)),
        ],
        child: Column(
          children: [
            BlocSelector<SyncStatusBloc, SyncState, String>(
              selector: (s) => syncStatusText(s.status),
              builder: (_, label) => Text('Current status: $label'),
            ),
            BlocSelector<SyncStatusBloc, SyncState, ({int p, int c, int x})>(
              selector: (s) =>
                  (p: s.pendingCount, c: s.conflictCount, x: s.poisonCount),
              builder: (_, counts) => Column(
                children: [
                  Text('Pending: ${counts.p}'),
                  Text('Conflicts: ${counts.c}'),
                  Text('Poisoned: ${counts.x}'),
                ],
              ),
            ),
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () =>
                    context.read<SyncStatusBloc>().add(const SyncRequested()),
                child: const Text('Sync now'),
              ),
            ),
            BlocSelector<SyncStatusBloc, SyncState, bool>(
              selector: (s) => s.poisonCount > 0,
              builder: (context, hasPoison) => hasPoison
                  ? ElevatedButton(
                      onPressed: () => context.read<SyncStatusBloc>().add(
                        const RetryPoisonItemsRequested(),
                      ),
                      child: const Text('Retry failed'),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: BlocBuilder<WorkOrderListCubit, List<WorkOrder>>(
                builder: (context, items) {
                  if (items.isEmpty) {
                    return const Center(child: Text('No work orders yet'));
                  }
                  return ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return RepaintBoundary(
                        key: ValueKey(item.id),
                        child: Card(
                          child: ListTile(
                            onTap: () => _openEditForm(context, item),
                            title: Text(item.title),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${item.status} | ${item.syncState}'),
                                if (item.notes.isNotEmpty) Text(item.notes),
                              ],
                            ),
                            trailing: Text('v${item.serverVersion}'),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openCreateForm(context),
        child: const Icon(Icons.add),
      ),
    );
  }
}
