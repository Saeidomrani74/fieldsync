import 'dart:convert';

import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:uuid/uuid.dart';

abstract interface class WorkOrderPushClient {
  Future<PushOutcome> push(OutboxItem item);
}

sealed class PushOutcome {
  const PushOutcome();
}

final class PushSuccess extends PushOutcome {
  const PushSuccess({
    required this.serverVersion,
    required this.serverUpdatedAt,
  });

  final int serverVersion;
  final DateTime serverUpdatedAt;
}

final class PushTransientError extends PushOutcome {
  const PushTransientError(this.message);

  final String message;
}

final class PushPermanentError extends PushOutcome {
  const PushPermanentError(this.message);

  final String message;
}

final class PushConflict extends PushOutcome {
  const PushConflict({
    required this.serverVersion,
    required this.serverFields,
    required this.serverChangedKeys,
    required this.serverUpdatedAt,
  });

  final int serverVersion;
  final Map<String, String> serverFields;
  final Set<String> serverChangedKeys;
  final DateTime serverUpdatedAt;
}

class OutboxPushWorker {
  OutboxPushWorker(
    this._store,
    this._client, {
    DateTime Function()? now,
    String Function()? generateId,
  }) : _now = now ?? _utcNow,
       _generateId = generateId ?? const Uuid().v4;

  static const int maxRetries = 5;

  final WorkOrderLocalStore _store;
  final WorkOrderPushClient _client;
  final DateTime Function() _now;
  final String Function() _generateId;
  bool _recoveredInFlightRows = false;
  bool _draining = false;

  Future<bool> drainOnce() async {
    if (_draining) return false;
    _draining = true;
    try {
      if (!_recoveredInFlightRows) {
        await _store.resetInFlightToPending();
        _recoveredInFlightRows = true;
      }

      final item = await _store.claimNextReadyOutboxItem(_now());
      if (item == null) return false;

      final outcome = await _client.push(item);
      switch (outcome) {
        case PushSuccess():
          await _store.completeOutboxItem(
            item,
            serverVersion: outcome.serverVersion,
            serverUpdatedAt: outcome.serverUpdatedAt,
          );
        case PushTransientError():
          final retryCount = item.retryCount + 1;
          final poison = retryCount >= maxRetries;
          await _store.retryOutboxItem(
            item,
            retryCount: retryCount,
            message: outcome.message,
            nextRetryAt: poison ? null : _now().add(_backoff(retryCount)),
            poison: poison,
          );
        case PushPermanentError():
          await _store.poisonOutboxItem(item, outcome.message);
        case PushConflict():
          final changedFields = jsonDecode(item.changedFieldsJson);
          if (changedFields is! Map<String, dynamic> ||
              changedFields.values.any((value) => value is! String)) {
            throw FormatException(
              'Invalid changed_fields_json for outbox item ${item.id}',
            );
          }
          if (!outcome.serverFields.keys.toSet().containsAll(
            outcome.serverChangedKeys,
          )) {
            throw FormatException(
              'Conflict response is missing changed server fields',
            );
          }
          await _store.resolveOutboxConflict(
            item,
            serverFields: outcome.serverFields,
            serverChangedKeys: outcome.serverChangedKeys,
            serverUpdatedAt: outcome.serverUpdatedAt,
            serverVersion: outcome.serverVersion,
            generateIdempotencyKey: _generateId,
          );
      }

      return true;
    } finally {
      _draining = false;
    }
  }

  Duration _backoff(int retryCount) {
    final exponent = retryCount - 1;
    final seconds = exponent >= 6 ? 60 : 2 * (1 << exponent);
    return Duration(seconds: seconds > 60 ? 60 : seconds);
  }
}

DateTime _utcNow() => DateTime.now().toUtc();
