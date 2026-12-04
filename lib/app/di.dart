import 'package:api_client/api_client.dart';
import 'package:dio/dio.dart';
import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/features/auth/data/api_auth_repository.dart';
import 'package:fieldsync/features/auth/data/in_memory_token_storage.dart';
import 'package:fieldsync/features/auth/domain/auth_repository.dart';
import 'package:fieldsync/features/auth/presentation/bloc/login_bloc.dart';
import 'package:fieldsync/features/sync/data/fake_sync_repository.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';

import 'package:get_it/get_it.dart';

final getIt = GetIt.instance;

const _refreshDioInstanceName = 'authRefresh';

void setupDi({
  Dio? dio,
  Dio? refreshDio,
  TokenStorage? tokenStorage,
  AuthState? authState,
}) {
  if (!getIt.isRegistered<SyncRepository>()) {
    getIt.registerLazySingleton<SyncRepository>(() => FakeSyncRepository());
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
