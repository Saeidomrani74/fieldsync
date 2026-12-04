import 'package:api_client/api_client.dart' as api;
import 'package:dio/dio.dart';
import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/auth/domain/auth_repository.dart';

class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository({required this._dio, required this._storage});

  final Dio _dio;
  final api.TokenStorage _storage;

  @override
  Future<Result<void, Failure>> login({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        '/auth/login',
        data: {'email': email, 'password': password},
      );
      final body = response.data;
      if (body is! Map ||
          body['accessToken'] is! String ||
          body['refreshToken'] is! String ||
          (body['accessToken'] as String).isEmpty ||
          (body['refreshToken'] as String).isEmpty) {
        return const Err(UnknownFailure());
      }

      await _storage.write(
        api.AuthTokens(
          accessToken: body['accessToken'] as String,
          refreshToken: body['refreshToken'] as String,
        ),
      );
      return const Ok(null);
    } on DioException catch (error) {
      return Err(_mapApiFailure(api.mapDioException(error)));
    } catch (_) {
      return const Err(UnknownFailure());
    }
  }

  Failure _mapApiFailure(api.ApiFailure failure) => switch (failure) {
    api.NetworkFailure() => const NetworkFailure(),
    api.UnauthorizedFailure() => const UnauthorizedFailure(),
    api.NotFoundFailure() => const NotFoundFailure(),
    api.ValidationFailure() => const ValidationFailure(),
    api.ServerFailure(:final statusCode) => ServerFailure(statusCode ?? 500),
    api.CancelledFailure() => const CancelledFailure(),
    api.UnknownApiFailure() => const UnknownFailure(),
  };
}
