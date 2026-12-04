import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'app/auth_state.dart';
import 'app/di.dart';
import 'app/router.dart';
import 'features/auth/presentation/bloc/login_bloc.dart';
import 'features/sync/domain/sync_repository.dart';
import 'features/sync/domain/sync_status.dart';
import 'features/sync/presentation/bloc/sync_event.dart';
import 'features/sync/presentation/bloc/sync_state.dart';
import 'features/sync/presentation/bloc/sync_status_bloc.dart';
import 'features/sync/presentation/bloc/sync_status_text.dart';

void main() {
  setupDi();
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.authState});

  final AuthState? authState;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final AuthState _authState = widget.authState ?? AuthState();
  late final GoRouter _router = createAppRouter(
    authState: _authState,
    createLoginBloc: () => getIt<LoginBloc>(param1: _authState),
    home: const MyHomePage(title: 'Field Sync Home Page'),
  );

  @override
  void dispose() {
    _router.dispose();
    if (widget.authState == null) {
      _authState.dispose();
    }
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

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text(widget.title),
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            BlocProvider(
              create: (context) =>
                  SyncStatusBloc(repository: getIt<SyncRepository>()),

              child: BlocSelector<SyncStatusBloc, SyncState, SyncStatus>(
                selector: (state) {
                  return state.status;
                },
                builder: (context, status) {
                  return Column(
                    children: [
                      ElevatedButton(
                        onPressed: () => context.read<SyncStatusBloc>().add(
                          const SyncRequested(),
                        ),
                        child: Text('Sync now'),
                      ),
                      Text('Current status: ${syncStatusText(status)}'),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
