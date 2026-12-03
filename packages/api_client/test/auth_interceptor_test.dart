import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

void main() {
  group('AuthInterceptor', () {
    test('refreshes once for 10 parallel unauthorized requests', () async {
      const oldTokens = AuthTokens(
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );
      const newTokens = AuthTokens(
        accessToken: 'new-access',
        refreshToken: 'new-refresh',
      );
      final storage = _MemoryTokenStorage(oldTokens);
      var refreshCount = 0;
      final dio = Dio();
      dio.httpClientAdapter = _AuthTestAdapter((options) {
        final authorization = options.headers['Authorization'];
        return authorization == 'Bearer new-access' ? 200 : 401;
      });
      dio.interceptors.add(
        AuthInterceptor(
          dio: dio,
          storage: storage,
          refreshTokens: (refreshToken) async {
            expect(refreshToken, oldTokens.refreshToken);
            refreshCount++;
            await Future<void>.delayed(const Duration(milliseconds: 25));
            return newTokens;
          },
        ),
      );
      addTearDown(dio.close);

      final responses = await Future.wait(
        List.generate(10, (index) => dio.get<dynamic>('/request/$index')),
      );

      expect(responses, hasLength(10));
      expect(
        responses.map((response) => response.statusCode),
        everyElement(200),
      );
      expect(refreshCount, 1);
      expect(await storage.read(), newTokens);
    });

    test('clears storage and expires the session when refresh fails', () async {
      const oldTokens = AuthTokens(
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );
      final storage = _MemoryTokenStorage(oldTokens);
      var refreshCount = 0;
      var sessionExpiredCount = 0;
      final dio = Dio();
      dio.httpClientAdapter = _AuthTestAdapter((_) => 401);
      dio.interceptors.add(
        AuthInterceptor(
          dio: dio,
          storage: storage,
          refreshTokens: (_) async {
            refreshCount++;
            throw StateError('refresh failed');
          },
          onSessionExpired: () => sessionExpiredCount++,
        ),
      );
      addTearDown(dio.close);

      await expectLater(
        dio.get<dynamic>('/request'),
        throwsA(
          isA<DioException>().having(
            (error) => error.response?.statusCode,
            'status code',
            401,
          ),
        ),
      );

      expect(refreshCount, 1);
      expect(await storage.read(), isNull);
      expect(sessionExpiredCount, 1);
    });

    test('does not refresh for non-401 responses', () async {
      const tokens = AuthTokens(
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );
      final storage = _MemoryTokenStorage(tokens);
      var refreshCount = 0;
      final dio = Dio();
      dio.httpClientAdapter = _AuthTestAdapter((_) => 500);
      dio.interceptors.add(
        AuthInterceptor(
          dio: dio,
          storage: storage,
          refreshTokens: (_) async {
            refreshCount++;
            return tokens;
          },
        ),
      );
      addTearDown(dio.close);

      await expectLater(
        dio.get<dynamic>('/request'),
        throwsA(
          isA<DioException>().having(
            (error) => error.response?.statusCode,
            'status code',
            500,
          ),
        ),
      );

      expect(refreshCount, 0);
    });
  });
}

class _MemoryTokenStorage implements TokenStorage {
  _MemoryTokenStorage(this.tokens);

  AuthTokens? tokens;

  @override
  Future<AuthTokens?> read() async => tokens;

  @override
  Future<void> write(AuthTokens tokens) async {
    this.tokens = tokens;
  }

  @override
  Future<void> clear() async {
    tokens = null;
  }
}

class _AuthTestAdapter implements HttpClientAdapter {
  _AuthTestAdapter(this.statusForRequest);

  final int Function(RequestOptions options) statusForRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final statusCode = statusForRequest(options);
    return ResponseBody.fromString(
      '{"status":$statusCode}',
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
