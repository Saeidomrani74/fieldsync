import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fieldsync/core/error/failure.dart' as domain;
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/auth/data/api_auth_repository.dart';
import 'package:fieldsync/features/auth/data/in_memory_token_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('posts credentials and stores returned tokens', () async {
    RequestOptions? sentRequest;
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    dio.httpClientAdapter = _TestAdapter((options) {
      sentRequest = options;
      return ResponseBody.fromString(
        jsonEncode({'accessToken': 'access-1', 'refreshToken': 'refresh-1'}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    });
    final storage = InMemoryTokenStorage();
    final repository = ApiAuthRepository(dio: dio, storage: storage);
    addTearDown(dio.close);

    final result = await repository.login(
      email: 'person@example.test',
      password: 'secret',
    );

    expect(result, isA<Ok<void, domain.Failure>>());
    expect(sentRequest?.method, 'POST');
    expect(sentRequest?.path, '/auth/login');
    expect(sentRequest?.data, {
      'email': 'person@example.test',
      'password': 'secret',
    });
    final storedTokens = await storage.read();
    expect(storedTokens?.accessToken, 'access-1');
    expect(storedTokens?.refreshToken, 'refresh-1');
  });

  test('maps an unauthorized response to a domain failure', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    dio.httpClientAdapter = _TestAdapter(
      (_) => ResponseBody.fromString('{}', 401),
    );
    final repository = ApiAuthRepository(
      dio: dio,
      storage: InMemoryTokenStorage(),
    );
    addTearDown(dio.close);

    final result = await repository.login(
      email: 'person@example.test',
      password: 'wrong',
    );

    expect(result, isA<Err<void, domain.Failure>>());
    switch (result) {
      case Err(:final error):
        expect(error, isA<domain.UnauthorizedFailure>());
      case Ok():
        fail('Expected login to fail');
    }
  });
}

class _TestAdapter implements HttpClientAdapter {
  _TestAdapter(this.respond);

  final ResponseBody Function(RequestOptions options) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options);

  @override
  void close({bool force = false}) {}
}
