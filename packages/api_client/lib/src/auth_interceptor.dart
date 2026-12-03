import 'token_storage.dart';
import 'package:dio/dio.dart';

typedef TokenRefresher = Future<AuthTokens> Function(String refreshToken);

class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required this._dio,
    required this._storage,
    required this._refreshTokens,
    this.onSessionExpired,
  });

  static const _retriedKey = 'auth_retried';
  final Dio _dio;
  final TokenStorage _storage;
  final TokenRefresher _refreshTokens;
  final void Function()? onSessionExpired;
  Future<AuthTokens?>? _refreshFuture;

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    try {
      final tokens = await _storage.read();
      if (tokens != null) {
        options.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
      }
      handler.next(options);
    } catch (error, stackTrace) {
      handler.reject(
        DioException(
          requestOptions: options,
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final requestOptions = err.requestOptions;
    if (err.response?.statusCode != 401 ||
        requestOptions.extra[_retriedKey] == true) {
      handler.next(err);
      return;
    }

    late final AuthTokens? storedTokens;
    try {
      storedTokens = await _storage.read();
    } catch (error, stackTrace) {
      handler.reject(
        DioException(
          requestOptions: requestOptions,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return;
    }

    if (storedTokens == null) {
      handler.next(err);
      return;
    }

    final authorization = requestOptions.headers['Authorization'];
    final failedAccessToken =
        authorization is String && authorization.startsWith('Bearer ')
        ? authorization.substring('Bearer '.length)
        : null;

    AuthTokens? tokens;
    try {
      tokens = failedAccessToken != storedTokens.accessToken
          ? storedTokens
          : await _refreshTokensSingleFlight(storedTokens.refreshToken);
    } catch (error, stackTrace) {
      handler.reject(
        DioException(
          requestOptions: requestOptions,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return;
    }

    if (tokens == null) {
      handler.next(err);
      return;
    }

    requestOptions.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
    requestOptions.extra[_retriedKey] = true;
    try {
      handler.resolve(await _dio.fetch<dynamic>(requestOptions));
    } on DioException catch (retryError) {
      handler.next(retryError);
    } catch (error, stackTrace) {
      handler.reject(
        DioException(
          requestOptions: requestOptions,
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  Future<AuthTokens?> _refreshTokensSingleFlight(String refreshToken) async {
    final inFlight = _refreshFuture;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _performRefresh(refreshToken);
    _refreshFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_refreshFuture, future)) {
        _refreshFuture = null;
      }
    }
  }

  Future<AuthTokens?> _performRefresh(String refreshToken) async {
    late final AuthTokens tokens;
    try {
      tokens = await _refreshTokens(refreshToken);
    } catch (_) {
      await _storage.clear();
      onSessionExpired?.call();
      return null;
    }

    await _storage.write(tokens);
    return tokens;
  }
}
