import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';

final class DioWorkOrderPushClient implements WorkOrderPushClient {
  DioWorkOrderPushClient(this._dio);

  final Dio _dio;

  @override
  Future<PushOutcome> push(OutboxItem item) async {
    try {
      final decoded =
          jsonDecode(item.changedFieldsJson) as Map<String, dynamic>;
      final body = <String, dynamic>{
        'id': item.entityId,
        'operation': item.op,
        'baseVersion': item.baseVersion,
        for (final entry in decoded.entries)
          if (entry.value != null) entry.key: entry.value,
      };
      final response = await _dio.post<Object?>(
        '/work-orders/push',
        data: body,
        options: Options(
          headers: <String, Object?>{'Idempotency-Key': item.idempotencyKey},
        ),
      );
      final status = response.statusCode;
      if (status == 409) return _parseConflict(response.data);
      if (status == 200 || status == 201) {
        return _parseSuccess(response.data);
      }
      return _mapStatus(status);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 409) return _parseConflict(error.response?.data);
      if (status == 400 || status == 403 || status == 404 || status == 422) {
        return PushPermanentError(
          'HTTP $status: ${error.message ?? 'rejected'}',
        );
      }
      return PushTransientError(
        status == null ? error.message ?? error.type.name : 'HTTP $status',
      );
    }
  }

  PushOutcome _mapStatus(int? status) {
    if (status == 400 || status == 403 || status == 404 || status == 422) {
      return PushPermanentError('HTTP $status');
    }
    return PushTransientError(
      status == null ? 'Unknown HTTP status' : 'HTTP $status',
    );
  }

  PushOutcome _parseSuccess(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return const PushTransientError('Invalid success response body');
    }
    try {
      return PushSuccess(
        serverVersion: raw['serverVersion'] as int,
        serverUpdatedAt: DateTime.parse(raw['updatedAt'] as String)
            .toUtc(),
      );
    } on Object {
      return const PushTransientError('Malformed success payload');
    }
  }

  PushOutcome _parseConflict(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return const PushTransientError('Invalid 409 conflict body');
    }
    try {
      final rawFields = raw['serverFields'] as Map<Object?, Object?>;
      final fields = <String, String>{};
      for (final entry in rawFields.entries) {
        if (entry.key is! String || entry.value is! String) {
          throw const FormatException('Invalid server field');
        }
        fields[entry.key! as String] = entry.value! as String;
      }

      final rawChangedKeys = raw['serverChangedKeys'] as List<Object?>;
      if (rawChangedKeys.any((key) => key is! String)) {
        throw const FormatException('Invalid changed key');
      }

      return PushConflict(
        serverVersion: raw['serverVersion'] as int,
        serverFields: fields,
        serverChangedKeys: rawChangedKeys.cast<String>().toSet(),
        serverUpdatedAt: DateTime.parse(raw['serverUpdatedAt'] as String)
            .toUtc(),
      );
    } on Object {
      return const PushTransientError('Malformed 409 conflict payload');
    }
  }
}
