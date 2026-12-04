import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:uuid/uuid.dart';

class WorkOrderLocalStore {
  WorkOrderLocalStore(
    this._db, {
    String Function()? generateId,
    DateTime Function()? now,
  }) : _generateId = generateId ?? const Uuid().v4,
       _now = now ?? _utcNow;

  final AppDatabase _db;
  final String Function() _generateId;
  final DateTime Function() _now;

  Future<String> createOffline({
    required String title,
    required String notes,
    String status = 'open',
  }) async {
    final id = _generateId();
    final now = _now();
    final changedFields = {'title': title, 'status': status, 'notes': notes};

    await _db.transaction(() async {
      await _db
          .into(_db.workOrders)
          .insert(
            WorkOrdersCompanion.insert(
              id: id,
              title: title,
              status: status,
              notes: notes,
              serverVersion: const Value(0),
              updatedAt: now,
              syncState: const Value('pending'),
            ),
          );
      await _db
          .into(_db.outboxItems)
          .insert(
            OutboxItemsCompanion.insert(
              idempotencyKey: _generateId(),
              entityType: 'work_order',
              entityId: id,
              op: 'create',
              baseVersion: 0,
              changedFieldsJson: jsonEncode(changedFields),
              status: const Value('pending'),
              createdAt: now,
            ),
          );
    });

    return id;
  }

  Future<void> updateOffline({
    required String id,
    String? title,
    String? status,
    String? notes,
  }) async {
    await _db.transaction(() async {
      final existing = await (_db.select(
        _db.workOrders,
      )..where((row) => row.id.equals(id))).getSingleOrNull();
      if (existing == null) {
        throw StateError('Cannot update missing work order: $id');
      }

      final changedFields = <String, String>{};
      var titleValue = const Value<String>.absent();
      var statusValue = const Value<String>.absent();
      var notesValue = const Value<String>.absent();

      if (title != null && title != existing.title) {
        changedFields['title'] = title;
        titleValue = Value(title);
      }
      if (status != null && status != existing.status) {
        changedFields['status'] = status;
        statusValue = Value(status);
      }
      if (notes != null && notes != existing.notes) {
        changedFields['notes'] = notes;
        notesValue = Value(notes);
      }

      if (changedFields.isEmpty) return;

      final now = _now();
      await (_db.update(
        _db.workOrders,
      )..where((row) => row.id.equals(id))).write(
        WorkOrdersCompanion(
          title: titleValue,
          status: statusValue,
          notes: notesValue,
          updatedAt: Value(now),
          syncState: const Value('pending'),
        ),
      );
      await _db
          .into(_db.outboxItems)
          .insert(
            OutboxItemsCompanion.insert(
              idempotencyKey: _generateId(),
              entityType: 'work_order',
              entityId: id,
              op: 'update',
              baseVersion: existing.serverVersion,
              changedFieldsJson: jsonEncode(changedFields),
              status: const Value('pending'),
              createdAt: now,
            ),
          );
    });
  }

  Future<int> resetInFlightToPending() {
    return (_db.update(_db.outboxItems)
          ..where((item) => item.status.equals('in_flight')))
        .write(const OutboxItemsCompanion(status: Value('pending')));
  }
}

DateTime _utcNow() => DateTime.now().toUtc();
