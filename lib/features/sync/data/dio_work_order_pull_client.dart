import 'package:dio/dio.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';

abstract interface class WorkOrderPullClient {
  Future<PullOutcome> pull({required int afterSeq, int limit = 100});
}

sealed class PullOutcome {
  const PullOutcome();
}

final class PullSuccess extends PullOutcome {
  const PullSuccess({
    required this.items,
    required this.nextSeq,
    required this.hasMore,
  });

  final List<WorkOrderDelta> items;
  final int nextSeq;
  final bool hasMore;
}

final class PullTransientError extends PullOutcome {
  const PullTransientError(this.message);

  final String message;
}

final class PullPermanentError extends PullOutcome {
  const PullPermanentError(this.message);

  final String message;
}

final class DioWorkOrderPullClient implements WorkOrderPullClient {
  DioWorkOrderPullClient(this._dio);

  final Dio _dio;

  @override
  Future<PullOutcome> pull({required int afterSeq, int limit = 100}) async {
    try {
      final response = await _dio.get<Object?>(
        '/work-orders/delta',
        queryParameters: <String, Object?>{
          'afterSeq': afterSeq,
          'limit': limit,
        },
      );
      final status = response.statusCode;
      if (status == 200) return _parsePage(response.data, afterSeq);
      return _mapStatus(status);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 400 || status == 403 || status == 404 || status == 422) {
        return PullPermanentError(
          'HTTP $status: ${error.message ?? 'rejected'}',
        );
      }
      return PullTransientError(
        status == null ? error.message ?? error.type.name : 'HTTP $status',
      );
    }
  }

  PullOutcome _mapStatus(int? status) {
    if (status == 400 || status == 403 || status == 404 || status == 422) {
      return PullPermanentError('HTTP $status');
    }
    return PullTransientError(
      status == null ? 'Unknown HTTP status' : 'HTTP $status',
    );
  }

  PullOutcome _parsePage(Object? raw, int afterSeq) {
    if (raw is! Map<String, dynamic>) {
      return const PullTransientError('Invalid delta page body');
    }
    try {
      final nextSeq = raw['nextSeq'] as int;
      if (nextSeq < afterSeq) {
        return PullTransientError('Backward cursor: $nextSeq < $afterSeq');
      }
      final hasMore = raw['hasMore'] as bool;
      final rawItems = raw['items'] as List<Object?>;
      final items = <WorkOrderDelta>[];
      for (final entry in rawItems) {
        items.add(_parseDelta(entry));
      }
      return PullSuccess(items: items, nextSeq: nextSeq, hasMore: hasMore);
    } on Object {
      return const PullTransientError('Malformed delta page payload');
    }
  }

  WorkOrderDelta _parseDelta(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('Invalid delta item');
    }
    final type = raw['type'] as String;
    final id = raw['id'] as String;
    final serverVersion = raw['serverVersion'] as int;
    return switch (type) {
      'upsert' => WorkOrderDeltaUpsert(
        id: id,
        serverVersion: serverVersion,
        title: raw['title'] as String,
        status: raw['status'] as String,
        notes: raw['notes'] as String,
        updatedAt: DateTime.parse(raw['updatedAt'] as String).toUtc(),
      ),
      'tombstone' => WorkOrderDeltaTombstone(
        id: id,
        serverVersion: serverVersion,
        deletedAt: DateTime.parse(raw['deletedAt'] as String).toUtc(),
      ),
      _ => throw FormatException('Unknown delta type: $type'),
    };
  }
}
