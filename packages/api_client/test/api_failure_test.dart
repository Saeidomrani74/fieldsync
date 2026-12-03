import 'package:api_client/api_client.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

void main() {
  group('mapDioException', () {
    test('maps timeout exceptions to NetworkFailure', () {
      expect(
        mapDioException(_exception(DioExceptionType.connectionTimeout)),
        isA<NetworkFailure>(),
      );
      expect(
        mapDioException(_exception(DioExceptionType.receiveTimeout)),
        isA<NetworkFailure>(),
      );
    });

    test('maps connection errors to NetworkFailure', () {
      expect(
        mapDioException(_exception(DioExceptionType.connectionError)),
        isA<NetworkFailure>(),
      );
    });

    test('maps cancellation to CancelledFailure', () {
      expect(
        mapDioException(_exception(DioExceptionType.cancel)),
        isA<CancelledFailure>(),
      );
    });

    test('maps 401 to UnauthorizedFailure', () {
      expect(
        mapDioException(_exception(DioExceptionType.badResponse, 401)),
        isA<UnauthorizedFailure>(),
      );
    });

    test('maps 404 to NotFoundFailure', () {
      expect(
        mapDioException(_exception(DioExceptionType.badResponse, 404)),
        isA<NotFoundFailure>(),
      );
    });

    test('maps 422 to ValidationFailure', () {
      expect(
        mapDioException(_exception(DioExceptionType.badResponse, 422)),
        isA<ValidationFailure>(),
      );
    });

    test('maps 500 to ServerFailure', () {
      expect(
        mapDioException(_exception(DioExceptionType.badResponse, 500)),
        isA<ServerFailure>(),
      );
    });

    test(
      'maps exceptions without a recognized status to UnknownApiFailure',
      () {
        expect(
          mapDioException(_exception(DioExceptionType.unknown)),
          isA<UnknownApiFailure>(),
        );
        expect(
          mapDioException(_exception(DioExceptionType.badResponse, 403)),
          isA<UnknownApiFailure>(),
        );
      },
    );
  });
}

DioException _exception(DioExceptionType type, [int? statusCode]) {
  final requestOptions = RequestOptions(path: '/');
  return DioException(
    requestOptions: requestOptions,
    type: type,
    response: statusCode == null
        ? null
        : Response<dynamic>(
            requestOptions: requestOptions,
            statusCode: statusCode,
          ),
  );
}
