import 'package:api_client/api_client.dart';
import 'package:dio/dio.dart';
import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/auth/data/api_auth_repository.dart';
import 'package:fieldsync/features/auth/data/in_memory_token_storage.dart';
import 'package:fieldsync/features/auth/domain/auth_repository.dart';
import 'package:fieldsync/features/auth/presentation/bloc/login_bloc.dart';
import 'package:fieldsync/features/sync/data/auth_realtime_coordinator.dart';
import 'package:fieldsync/features/sync/data/dio_work_order_pull_client.dart';
import 'package:fieldsync/features/sync/data/dio_work_order_push_client.dart';
import 'package:fieldsync/features/sync/data/local_sync_repository.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';
import 'package:fieldsync/features/sync/data/realtime_sync_client.dart';
import 'package:fieldsync/features/sync/data/signalr_realtime_transport.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';

import 'package:get_it/get_it.dart';

final getIt = GetIt.instance;

const _refreshDioInstanceName = 'authRefresh';

void setupDi({
  Dio? dio,
  Dio? refreshDio,
  TokenStorage? tokenStorage,
  AuthState? authState,
  AppDatabase? database,
  WorkOrderPushClient? pushClient,
  WorkOrderPullClient? pullClient,
  RealtimeTransport? realtimeTransport,
  SyncRepository? syncRepository,
}) {
  if (!getIt.isRegistered<AppDatabase>()) {
    getIt.registerLazySingleton<AppDatabase>(
      () => database ?? AppDatabase.defaults(),
      dispose: (db) => db.close(),
    );
  }
  if (!getIt.isRegistered<WorkOrderLocalStore>()) {
    getIt.registerLazySingleton<WorkOrderLocalStore>(
      () => WorkOrderLocalStore(getIt<AppDatabase>()),
    );
  }
  if (!getIt.isRegistered<WorkOrderPushClient>()) {
    getIt.registerLazySingleton<WorkOrderPushClient>(
      () => pushClient ?? DioWorkOrderPushClient(getIt<Dio>()),
    );
  }
  if (!getIt.isRegistered<WorkOrderPullClient>()) {
    getIt.registerLazySingleton<WorkOrderPullClient>(
      () => pullClient ?? DioWorkOrderPullClient(getIt<Dio>()),
    );
  }
  if (!getIt.isRegistered<OutboxPushWorker>()) {
    getIt.registerLazySingleton<OutboxPushWorker>(
      () => OutboxPushWorker(
        getIt<WorkOrderLocalStore>(),
        getIt<WorkOrderPushClient>(),
      ),
    );
  }
  if (!getIt.isRegistered<SyncRepository>()) {
    getIt.registerLazySingleton<SyncRepository>(
      () =>
          syncRepository ??
          LocalSyncRepository(
            getIt<WorkOrderLocalStore>(),
            getIt<OutboxPushWorker>(),
            pullClient: getIt<WorkOrderPullClient>(),
          ),
      dispose: (repository) {
        if (repository case final LocalSyncRepository localRepository) {
          return localRepository.dispose();
        }
      },
    );
  }
  if (!getIt.isRegistered<AuthState>()) {
    getIt.registerSingleton<AuthState>(authState ?? AuthState());
  }
  if (!getIt.isRegistered<TokenStorage>()) {
    getIt.registerSingleton<TokenStorage>(
      tokenStorage ?? InMemoryTokenStorage(),
    );
  }
  if (!getIt.isRegistered<Dio>()) {
    getIt.registerSingleton<Dio>(dio ?? _createApiDio());
  }
  if (!getIt.isRegistered<Dio>(instanceName: _refreshDioInstanceName)) {
    getIt.registerSingleton<Dio>(
      refreshDio ?? _createApiDio(),
      instanceName: _refreshDioInstanceName,
    );
  }

  if (!getIt.isRegistered<RealtimeTransport>()) {
    final hubUrl = Uri.parse(getIt<Dio>().options.baseUrl)
        .replace(path: '/hubs/sync', query: null, fragment: null)
        .toString();
    getIt.registerSingleton<RealtimeTransport>(
      realtimeTransport ??
          SignalRRealtimeTransport(
            hubUrl: hubUrl,
            readAccessToken: () async =>
                (await getIt<TokenStorage>().read())?.accessToken,
          ),
    );
  }
  if (!getIt.isRegistered<RealtimeSyncClient>()) {
    getIt.registerLazySingleton<RealtimeSyncClient>(
      () => RealtimeSyncClient(
        transport: getIt<RealtimeTransport>(),
        onSyncNeeded: () async {
          await getIt<SyncRepository>().sync();
        },
      ),
    );
    getIt.registerSingleton<AuthRealtimeCoordinator>(
      AuthRealtimeCoordinator(
        authState: getIt<AuthState>(),
        realtimeSyncClient: getIt<RealtimeSyncClient>(),
      ),
      dispose: (coordinator) => coordinator.dispose(),
    );
  }

  final apiDio = getIt<Dio>();
  final bareRefreshDio = getIt<Dio>(instanceName: _refreshDioInstanceName);
  if (!apiDio.interceptors.any(
    (interceptor) => interceptor is AuthInterceptor,
  )) {
    apiDio.interceptors.add(
      AuthInterceptor(
        dio: apiDio,
        storage: getIt<TokenStorage>(),
        refreshTokens: (refreshToken) =>
            _refreshAuthTokens(bareRefreshDio, refreshToken),
        onSessionExpired: getIt<AuthState>().markUnauthenticated,
      ),
    );
  }
  if (!getIt.isRegistered<AuthRepository>()) {
    getIt.registerLazySingleton<AuthRepository>(
      () => ApiAuthRepository(
        dio: getIt<Dio>(instanceName: _refreshDioInstanceName),
        storage: getIt<TokenStorage>(),
      ),
    );
  }
  if (!getIt.isRegistered<LoginBloc>()) {
    getIt.registerFactoryParam<LoginBloc, AuthStateListenable, void>(
      (authState, _) =>
          LoginBloc(repository: getIt<AuthRepository>(), authState: authState),
    );
  }
}

Dio _createApiDio() => Dio(
  BaseOptions(
    baseUrl: const String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: 'http://localhost:5000',
    ),
  ),
);

Future<AuthTokens> _refreshAuthTokens(Dio dio, String refreshToken) async {
  final response = await dio.post<dynamic>(
    '/auth/refresh',
    data: {'refreshToken': refreshToken},
  );
  final body = response.data;
  if (body is! Map ||
      body['accessToken'] is! String ||
      body['refreshToken'] is! String ||
      (body['accessToken'] as String).isEmpty ||
      (body['refreshToken'] as String).isEmpty) {
    throw const FormatException('Invalid token refresh response');
  }

  return AuthTokens(
    accessToken: body['accessToken'] as String,
    refreshToken: body['refreshToken'] as String,
  );
}
