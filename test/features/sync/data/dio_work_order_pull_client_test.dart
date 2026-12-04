import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fieldsync/features/sync/data/dio_work_order_pull_client.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final updatedAt = DateTime.parse('2026-12-04T10:00:00-04:00');

  test('requests a delta page and parses upserts and tombstones', () async {
    RequestOptions? sentRequest;
    final client = _client((options) {
      sentRequest = options;
      return _jsonResponse({
        'nextSeq': 12,
        'hasMore': true,
        'items': [
          {
            'type': 'upsert',
            'id': 'work-order-1',
            'serverVersion': 3,
            'title': 'Updated',
            'status': 'open',
            'notes': 'Note',
            'updatedAt': updatedAt.toIso8601String(),
          },
          {
            'type': 'tombstone',
            'id': 'work-order-2',
            'serverVersion': 5,
            'deletedAt': updatedAt.toIso8601String(),
          },
        ],
      }, 200);
    });
    addTearDown(client.dio.close);

    final outcome = await client.pull(afterSeq: 10, limit: 25);

    expect(outcome, isA<PullSuccess>());
    final success = outcome as PullSuccess;
    expect(success.nextSeq, 12);
    expect(success.hasMore, isTrue);
    expect(success.items, hasLength(2));
    final upsert = success.items[0] as WorkOrderDeltaUpsert;
    expect(upsert.id, 'work-order-1');
    expect(upsert.serverVersion, 3);
    expect(upsert.title, 'Updated');
    expect(upsert.status, 'open');
    expect(upsert.notes, 'Note');
    expect(upsert.updatedAt, updatedAt.toUtc());
    final tombstone = success.items[1] as WorkOrderDeltaTombstone;
    expect(tombstone.id, 'work-order-2');
    expect(tombstone.serverVersion, 5);
    expect(tombstone.deletedAt, updatedAt.toUtc());
    expect(sentRequest?.path, '/work-orders/delta');
    expect(sentRequest?.queryParameters, {'afterSeq': 10, 'limit': 25});
  });

  test('accepts an empty page without advancing the cursor', () async {
    final client = _client(
      (_) => _jsonResponse({
        'nextSeq': 10,
        'hasMore': false,
        'items': <Object?>[],
      }, 200),
    );
    addTearDown(client.dio.close);

    final outcome = await client.pull(afterSeq: 10);

    expect(outcome, isA<PullSuccess>());
    final success = outcome as PullSuccess;
    expect(success.items, isEmpty);
    expect(success.nextSeq, 10);
    expect(success.hasMore, isFalse);
  });

  test('rejects a backward cursor as transient', () async {
    final client = _client(
      (_) => _jsonResponse({
        'nextSeq': 9,
        'hasMore': false,
        'items': <Object?>[],
      }, 200),
    );
    addTearDown(client.dio.close);

    expect(await client.pull(afterSeq: 10), isA<PullTransientError>());
  });

  test('rejects an unknown delta type as transient', () async {
    final client = _client(
      (_) => _jsonResponse({
        'nextSeq': 11,
        'hasMore': false,
        'items': [
          {'type': 'unknown', 'id': 'work-order-1', 'serverVersion': 3},
        ],
      }, 200),
    );
    addTearDown(client.dio.close);

    expect(await client.pull(afterSeq: 10), isA<PullTransientError>());
  });

  test('maps 401 to a transient error', () async {
    final client = _client(
      (_) => _jsonResponse({'error': 'unauthorized'}, 401),
    );
    addTearDown(client.dio.close);

    expect(await client.pull(afterSeq: 0), isA<PullTransientError>());
  });

  test('maps 503 to a transient error', () async {
    final client = _client((_) => _jsonResponse({'error': 'unavailable'}, 503));
    addTearDown(client.dio.close);

    expect(await client.pull(afterSeq: 0), isA<PullTransientError>());
  });

  test('maps timeout errors to transient errors', () async {
    final client = _client((options) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionTimeout,
      );
    });
    addTearDown(client.dio.close);

    expect(await client.pull(afterSeq: 0), isA<PullTransientError>());
  });

  test('maps 422 to a permanent error', () async {
    final client = _client((_) => _jsonResponse({'error': 'invalid'}, 422));
    addTearDown(client.dio.close);

    expect(await client.pull(afterSeq: 0), isA<PullPermanentError>());
  });
}

_ClientWithDio _client(ResponseBody Function(RequestOptions) respond) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = _TestAdapter(respond);
  return _ClientWithDio(DioWorkOrderPullClient(dio), dio);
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

class _ClientWithDio {
  const _ClientWithDio(this.client, this.dio);

  final DioWorkOrderPullClient client;
  final Dio dio;

  Future<PullOutcome> pull({required int afterSeq, int limit = 100}) {
    return client.pull(afterSeq: afterSeq, limit: limit);
  }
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
