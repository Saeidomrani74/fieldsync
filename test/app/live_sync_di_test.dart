import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/app/di.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/local_sync_repository.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';
import 'package:fieldsync/features/sync/data/realtime_sync_client.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() async {
    await getIt.reset();
  });

  test(
    'auth gates realtime sync and getIt.reset disposes live sync services',
    () async {
      final authState = AuthState();
      final database = _TrackingDatabase();
      final transport = _FakeRealtimeTransport();
      final deltaRequested = Completer<RequestOptions>();
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
      dio.httpClientAdapter = _TestAdapter((options) async {
        if (options.path == '/work-orders/delta') {
          if (!deltaRequested.isCompleted) deltaRequested.complete(options);
          return ResponseBody.fromString(
            jsonEncode({'items': [], 'nextSeq': 0, 'hasMore': false}),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }
        return ResponseBody.fromString('{}', 200);
      });
      addTearDown(() async {
        await getIt.reset();
        dio.close();
        authState.dispose();
      });

      setupDi(
        dio: dio,
        authState: authState,
        database: database,
        pushClient: _SuccessfulPushClient(),
        realtimeTransport: transport,
      );

      expect(transport.connectCount, 0);
      expect(transport.disconnectCount, 0);
      expect(getIt.isRegistered<SyncRepository>(), isTrue);
      expect(getIt<SyncRepository>(), isA<LocalSyncRepository>());

      authState.markAuthenticated();
      final request = await deltaRequested.future;
      expect(request.path, '/work-orders/delta');
      expect(request.queryParameters['afterSeq'], 0);
      expect(transport.connectCount, 1);

      authState.markUnauthenticated();
      await Future<void>.delayed(Duration.zero);
      expect(transport.disconnectCount, 1);

      await getIt.reset();
      expect(transport.disconnectCount, 2);
      expect(database.closeCount, 1);
      expect(getIt.isRegistered<SyncRepository>(), isFalse);
      dio.close();
    },
  );
}

final class _TrackingDatabase extends AppDatabase {
  _TrackingDatabase() : super(NativeDatabase.memory());

  int closeCount = 0;

  @override
  Future<void> close() {
    closeCount++;
    return super.close();
  }
}

final class _FakeRealtimeTransport implements RealtimeTransport {
  StreamController<RealtimeHint>? _stream;
  int connectCount = 0;
  int disconnectCount = 0;

  @override
  Future<Stream<RealtimeHint>> connect() async {
    connectCount++;
    final stream = StreamController<RealtimeHint>.broadcast();
    _stream = stream;
    return stream.stream;
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
    final stream = _stream;
    _stream = null;
    if (stream != null && !stream.isClosed) await stream.close();
  }
}

final class _SuccessfulPushClient implements WorkOrderPushClient {
  @override
  Future<PushOutcome> push(OutboxItem item) async =>
      PushSuccess(serverVersion: 1, serverUpdatedAt: DateTime.utc(2026, 12, 4));
}

final class _TestAdapter implements HttpClientAdapter {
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
