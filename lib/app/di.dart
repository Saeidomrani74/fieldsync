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

void setupDi({Dio? dio, TokenStorage? tokenStorage}) {
  if (!getIt.isRegistered<SyncRepository>()) {
    getIt.registerLazySingleton<SyncRepository>(() => FakeSyncRepository());
  }
  if (!getIt.isRegistered<TokenStorage>()) {
    getIt.registerSingleton<TokenStorage>(
      tokenStorage ?? InMemoryTokenStorage(),
    );
  }
  if (!getIt.isRegistered<Dio>()) {
    getIt.registerSingleton<Dio>(
      dio ??
          Dio(
            BaseOptions(
              baseUrl: const String.fromEnvironment(
                'API_BASE_URL',
                defaultValue: 'http://localhost:5000',
              ),
            ),
          ),
    );
  }
  if (!getIt.isRegistered<AuthRepository>()) {
    getIt.registerLazySingleton<AuthRepository>(
      () =>
          ApiAuthRepository(dio: getIt<Dio>(), storage: getIt<TokenStorage>()),
    );
  }
  if (!getIt.isRegistered<LoginBloc>()) {
    getIt.registerFactoryParam<LoginBloc, AuthStateListenable, void>(
      (authState, _) =>
          LoginBloc(repository: getIt<AuthRepository>(), authState: authState),
    );
  }
}
