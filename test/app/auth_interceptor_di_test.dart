import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:dio/dio.dart';
import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/app/di.dart';
import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/auth/domain/auth_repository.dart';
import 'package:fieldsync/features/auth/data/in_memory_token_storage.dart';
import 'package:fieldsync/features/sync/data/realtime_sync_client.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';
import 'package:fieldsync/features/sync/domain/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() async {
    await getIt.reset();
  });

  test('uses the bare refresh client and retries parallel 401s once', () async {
    const oldTokens = AuthTokens(
      accessToken: 'old-access',
      refreshToken: 'old-refresh',
    );
    const newTokens = AuthTokens(
      accessToken: 'new-access',
      refreshToken: 'new-refresh',
    );
    final storage = InMemoryTokenStorage();
    await storage.write(oldTokens);
    final authState = AuthState()..markAuthenticated();
    var refreshCount = 0;
    var mainRequestCount = 0;
    RequestOptions? refreshRequest;
    final apiDio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    final refreshDio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    apiDio.httpClientAdapter = _TestAdapter((options) async {
      mainRequestCount++;
      return ResponseBody.fromString(
        jsonEncode({'ok': true}),
        options.headers['Authorization'] == 'Bearer new-access' ? 200 : 401,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    });
    refreshDio.httpClientAdapter = _TestAdapter((options) async {
      refreshCount++;
      refreshRequest = options;
      await Future<void>.delayed(const Duration(milliseconds: 25));
      return ResponseBody.fromString(
        jsonEncode({
          'accessToken': newTokens.accessToken,
          'refreshToken': newTokens.refreshToken,
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    });
    addTearDown(() async {
      await getIt.reset();
      apiDio.close();
      refreshDio.close();
      authState.dispose();
    });

    setupDi(
      dio: apiDio,
      refreshDio: refreshDio,
      tokenStorage: storage,
      authState: authState,
      realtimeTransport: _NoopRealtimeTransport(),
      syncRepository: _NoopSyncRepository(),
    );

    final responses = await Future.wait(
      List.generate(10, (index) => getIt<Dio>().get<dynamic>('/items/$index')),
    );

    expect(responses, hasLength(10));
    expect(responses.map((response) => response.statusCode), everyElement(200));
    expect(mainRequestCount, 20);
    expect(refreshCount, 1);
    expect(refreshRequest?.path, '/auth/refresh');
    expect(refreshRequest?.headers['Authorization'], isNull);
    expect(refreshRequest?.data, {'refreshToken': oldTokens.refreshToken});
    final storedTokens = await storage.read();
    expect(storedTokens?.accessToken, newTokens.accessToken);
    expect(storedTokens?.refreshToken, newTokens.refreshToken);
    expect(authState.isAuthenticated, isTrue);
  });

  test(
    'clears tokens and expires auth state when refresh returns 401',
    () async {
      const tokens = AuthTokens(
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );
      final storage = InMemoryTokenStorage();
      await storage.write(tokens);
      final authState = AuthState()..markAuthenticated();
      var refreshCount = 0;
      final apiDio = Dio(BaseOptions(baseUrl: 'https://example.test'));
      final refreshDio = Dio(BaseOptions(baseUrl: 'https://example.test'));
      apiDio.httpClientAdapter = _TestAdapter(
        (_) async => ResponseBody.fromString('{}', 401),
      );
      refreshDio.httpClientAdapter = _TestAdapter((_) async {
        refreshCount++;
        return ResponseBody.fromString('{}', 401);
      });
      addTearDown(() async {
        await getIt.reset();
        apiDio.close();
        refreshDio.close();
        authState.dispose();
      });

      setupDi(
        dio: apiDio,
        refreshDio: refreshDio,
        tokenStorage: storage,
        authState: authState,
        realtimeTransport: _NoopRealtimeTransport(),
        syncRepository: _NoopSyncRepository(),
      );

      await expectLater(
        getIt<Dio>().get<dynamic>('/private'),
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
      expect(authState.isAuthenticated, isFalse);
    },
  );

  test('login uses the bare Dio even when stale tokens are stored', () async {
    const staleTokens = AuthTokens(
      accessToken: 'stale-access',
      refreshToken: 'stale-refresh',
    );
    final storage = InMemoryTokenStorage();
    await storage.write(staleTokens);
    final authState = AuthState();
    var mainRequestCount = 0;
    var bareRequestCount = 0;
    final apiDio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    final bareDio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    apiDio.httpClientAdapter = _TestAdapter((_) async {
      mainRequestCount++;
      return ResponseBody.fromString('{}', 401);
    });
    bareDio.httpClientAdapter = _TestAdapter((options) async {
      bareRequestCount++;
      if (options.path == '/auth/refresh') {
        return ResponseBody.fromString('{}', 401);
      }
      return ResponseBody.fromString(
        jsonEncode({
          'accessToken': 'new-access',
          'refreshToken': 'new-refresh',
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    });
    addTearDown(() async {
      await getIt.reset();
      apiDio.close();
      bareDio.close();
      authState.dispose();
    });

    setupDi(
      dio: apiDio,
      refreshDio: bareDio,
      tokenStorage: storage,
      authState: authState,
    );

    final result = await getIt<AuthRepository>().login(
      email: 'person@example.test',
      password: 'secret',
    );

    expect(result, isA<Ok<void, Failure>>());
    expect(mainRequestCount, 0);
    expect(bareRequestCount, 1);
    final storedTokens = await storage.read();
    expect(storedTokens?.accessToken, 'new-access');
    expect(storedTokens?.refreshToken, 'new-refresh');
    expect(authState.isAuthenticated, isFalse);
  });
}

class _TestAdapter implements HttpClientAdapter {
  _TestAdapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions options) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => respond(options);

  @override
  void close({bool force = false}) {}
}

final class _NoopRealtimeTransport implements RealtimeTransport {
  StreamController<RealtimeHint>? _controller;

  @override
  Future<Stream<RealtimeHint>> connect() async {
    final controller = StreamController<RealtimeHint>();
    _controller = controller;
    return controller.stream;
  }

  @override
  Future<void> disconnect() async {
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }
  }
}

final class _NoopSyncRepository implements SyncRepository {
  @override
  Stream<SyncStatus> watchStatus() => const Stream.empty();

  @override
  Stream<OutboxSummary> watchOutboxSummary() => const Stream.empty();

  @override
  Stream<int> watchConflictCount() => const Stream.empty();

  @override
  Future<Result<void, Failure>> sync() async => const Ok<void, Failure>(null);

  @override
  Future<void> retryPoisonItems() async {}
}
