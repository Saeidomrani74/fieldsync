import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/dio_work_order_push_client.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final updatedAt = DateTime.parse('2026-12-04T10:00:00-04:00');

  test('posts an idempotency key and parses a successful response', () async {
    RequestOptions? sentRequest;
    final client = _client((options) {
      sentRequest = options;
      return _jsonResponse({
        'serverVersion': 3,
        'updatedAt': updatedAt.toIso8601String(),
      }, 200);
    });
    addTearDown(client.dio.close);

    final outcome = await client.push(_outboxItem());

    expect(outcome, isA<PushSuccess>());
    final success = outcome as PushSuccess;
    expect(success.serverVersion, 3);
    expect(success.serverUpdatedAt, updatedAt.toUtc());
    expect(sentRequest?.headers['Idempotency-Key'], 'idempotency-key-1');
    expect(sentRequest?.data, {
      'id': 'work-order-1',
      'operation': 'update',
      'baseVersion': 2,
      'title': 'Updated title',
      'status': 'open',
      'notes': 'Updated notes',
    });
  });

  test('omits null changed fields from the request body', () async {
    RequestOptions? sentRequest;
    final client = _client((options) {
      sentRequest = options;
      return _jsonResponse({
        'serverVersion': 3,
        'updatedAt': updatedAt.toIso8601String(),
      }, 200);
    });
    addTearDown(client.dio.close);

    await client.push(
      _outboxItem(
        changedFieldsJson: jsonEncode({
          'title': 'Updated title',
          'status': null,
          'notes': 'Updated notes',
        }),
      ),
    );

    expect(sentRequest?.data, {
      'id': 'work-order-1',
      'operation': 'update',
      'baseVersion': 2,
      'title': 'Updated title',
      'notes': 'Updated notes',
    });
  });

  test('parses a 409 conflict snapshot', () async {
    final client = _client(
      (_) => _jsonResponse({
        'serverVersion': 4,
        'serverFields': {'title': 'Server title', 'status': 'open'},
        'serverChangedKeys': ['title'],
        'serverUpdatedAt': updatedAt.toIso8601String(),
      }, 409),
    );
    addTearDown(client.dio.close);

    final outcome = await client.push(_outboxItem());

    expect(outcome, isA<PushConflict>());
    final conflict = outcome as PushConflict;
    expect(conflict.serverVersion, 4);
    expect(conflict.serverFields, {'title': 'Server title', 'status': 'open'});
    expect(conflict.serverChangedKeys, {'title'});
    expect(conflict.serverUpdatedAt, updatedAt.toUtc());
  });

  test('maps 422 to a permanent error', () async {
    final client = _client((_) => _jsonResponse({'error': 'invalid'}, 422));
    addTearDown(client.dio.close);

    expect(await client.push(_outboxItem()), isA<PushPermanentError>());
  });

  test('maps 401 to a transient error', () async {
    final client = _client(
      (_) => _jsonResponse({'error': 'unauthorized'}, 401),
    );
    addTearDown(client.dio.close);

    expect(await client.push(_outboxItem()), isA<PushTransientError>());
  });

  test('maps 503 to a transient error', () async {
    final client = _client((_) => _jsonResponse({'error': 'unavailable'}, 503));
    addTearDown(client.dio.close);

    expect(await client.push(_outboxItem()), isA<PushTransientError>());
  });

  test('maps timeout errors to transient errors', () async {
    final client = _client((options) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionTimeout,
      );
    });
    addTearDown(client.dio.close);

    expect(await client.push(_outboxItem()), isA<PushTransientError>());
  });

  test('treats a malformed 2xx response as transient', () async {
    final client = _client(
      (_) => ResponseBody.fromString('<html>login</html>', 200),
    );
    addTearDown(client.dio.close);

    expect(await client.push(_outboxItem()), isA<PushTransientError>());
  });
}

_ClientWithDio _client(ResponseBody Function(RequestOptions) respond) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = _TestAdapter(respond);
  return _ClientWithDio(DioWorkOrderPushClient(dio), dio);
}

ResponseBody _jsonResponse(Object body, int statusCode) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

OutboxItem _outboxItem({String? changedFieldsJson}) {
  return OutboxItem(
    id: 1,
    idempotencyKey: 'idempotency-key-1',
    entityType: 'work_order',
    entityId: 'work-order-1',
    op: 'update',
    baseVersion: 2,
    changedFieldsJson:
        changedFieldsJson ??
        jsonEncode({
          'title': 'Updated title',
          'status': 'open',
          'notes': 'Updated notes',
        }),
    status: 'in_flight',
    retryCount: 0,
    createdAt: DateTime.utc(2026, 12, 4),
  );
}

class _ClientWithDio {
  const _ClientWithDio(this.client, this.dio);

  final DioWorkOrderPushClient client;
  final Dio dio;

  Future<PushOutcome> push(OutboxItem item) => client.push(item);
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
