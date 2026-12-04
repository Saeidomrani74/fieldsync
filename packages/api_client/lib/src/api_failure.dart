import 'package:dio/dio.dart';

sealed class ApiFailure {
  const ApiFailure();
}

final class NetworkFailure extends ApiFailure {
  const NetworkFailure();
}

final class UnauthorizedFailure extends ApiFailure {
  const UnauthorizedFailure();
}

final class NotFoundFailure extends ApiFailure {
  const NotFoundFailure();
}

final class ValidationFailure extends ApiFailure {
  const ValidationFailure();
}

final class ServerFailure extends ApiFailure {
  const ServerFailure([this.statusCode]);

  final int? statusCode;
}

final class CancelledFailure extends ApiFailure {
  const CancelledFailure();
}

final class UnknownApiFailure extends ApiFailure {
  const UnknownApiFailure();
}

ApiFailure mapDioException(DioException error) {
  switch (error.type) {
    case DioExceptionType.cancel:
      return const CancelledFailure();
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.connectionError:
      return const NetworkFailure();
    default:
      break;
  }

  final statusCode = error.response?.statusCode;
  if (statusCode == null) {
    return const UnknownApiFailure();
  }

  if (statusCode >= 500) {
    return ServerFailure(statusCode);
  }

  return switch (statusCode) {
    401 => const UnauthorizedFailure(),
    404 => const NotFoundFailure(),
    400 || 422 => const ValidationFailure(),
    _ => const UnknownApiFailure(),
  };
}
