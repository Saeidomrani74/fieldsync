import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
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
      final pendingCreate =
          await (_db.select(_db.outboxItems)..where(
                (row) =>
                    row.entityType.equals('work_order') &
                    row.entityId.equals(id) &
                    row.op.equals('create') &
                    row.status.equals('pending'),
              ))
              .getSingleOrNull();

      if (pendingCreate != null) {
        final merged = Map<String, dynamic>.from(
          jsonDecode(pendingCreate.changedFieldsJson) as Map,
        )..addAll(changedFields);

        await (_db.update(
          _db.outboxItems,
        )..where((row) => row.id.equals(pendingCreate.id))).write(
          OutboxItemsCompanion(changedFieldsJson: Value(jsonEncode(merged))),
        );
      } else {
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
      }
    });
  }

  Future<void> applyDeltaPage({
    required List<WorkOrderDelta> changes,
    required int newLastSequence,
  }) async {
    await _db.transaction(() async {
      final currentLastSequence = await getLastSequence();
      if (newLastSequence < currentLastSequence) {
        throw StateError(
          'Cannot move sync cursor backwards from $currentLastSequence '
          'to $newLastSequence',
        );
      }

      for (final change in changes) {
        switch (change) {
          case WorkOrderDeltaUpsert():
            await _db
                .into(_db.workOrders)
                .insertOnConflictUpdate(
                  WorkOrdersCompanion.insert(
                    id: change.id,
                    title: change.title,
                    status: change.status,
                    notes: change.notes,
                    serverVersion: Value(change.serverVersion),
                    updatedAt: change.updatedAt,
                    deletedAt: const Value(null),
                    syncState: const Value('synced'),
                  ),
                );
          case WorkOrderDeltaTombstone():
            await _db
                .into(_db.workOrders)
                .insertOnConflictUpdate(
                  WorkOrdersCompanion.insert(
                    id: change.id,
                    title: '',
                    status: '',
                    notes: '',
                    serverVersion: Value(change.serverVersion),
                    updatedAt: change.deletedAt,
                    deletedAt: Value(change.deletedAt),
                    syncState: const Value('synced'),
                  ),
                );
        }
      }

      await _db
          .into(_db.syncMeta)
          .insertOnConflictUpdate(
            SyncMetaCompanion.insert(
              key: 'last_seq',
              value: newLastSequence.toString(),
            ),
          );
    });
  }

  Future<int> getLastSequence() async {
    final meta = await (_db.select(
      _db.syncMeta,
    )..where((row) => row.key.equals('last_seq'))).getSingleOrNull();
    if (meta == null) return 0;

    final sequence = int.tryParse(meta.value);
    if (sequence == null) {
      throw FormatException('Invalid sync_meta.last_seq: ${meta.value}');
    }
    return sequence;
  }

  SimpleSelectStatement<$WorkOrdersTable, WorkOrder> _activeWorkOrdersQuery() {
    return _db.select(_db.workOrders)
      ..where((row) => row.deletedAt.isNull())
      ..orderBy([
        (row) => OrderingTerm.desc(row.updatedAt),
        (row) => OrderingTerm.asc(row.id),
      ]);
  }

  Future<List<WorkOrder>> getActiveWorkOrders() =>
      _activeWorkOrdersQuery().get();

  Stream<List<WorkOrder>> watchActiveWorkOrders() =>
      _activeWorkOrdersQuery().watch();

  Stream<OutboxSummary> watchOutboxSummary() {
    final status = _db.outboxItems.status;
    final count = _db.outboxItems.id.count();
    return (_db.selectOnly(_db.outboxItems)
          ..addColumns([status, count])
          ..groupBy([status]))
        .watch()
        .map((rows) {
          var pendingCount = 0;
          var poisonCount = 0;
          for (final row in rows) {
            final itemStatus = row.read(status);
            final itemCount = row.read(count) ?? 0;
            if (itemStatus == 'pending' || itemStatus == 'in_flight') {
              pendingCount += itemCount;
            } else if (itemStatus == 'poison') {
              poisonCount += itemCount;
            }
          }
          return OutboxSummary(
            pendingCount: pendingCount,
            poisonCount: poisonCount,
          );
        });
  }

  Stream<int> watchConflictCount() {
    final count = _db.workOrders.id.count();
    return (_db.selectOnly(_db.workOrders)
          ..addColumns([count])
          ..where(
            _db.workOrders.deletedAt.isNull() &
                _db.workOrders.syncState.equals('conflict'),
          ))
        .watch()
        .map((rows) => rows.single.read(count) ?? 0);
  }

  Future<int> requeuePoisonItems() {
    return (_db.update(
      _db.outboxItems,
    )..where((item) => item.status.equals('poison'))).write(
      const OutboxItemsCompanion(
        status: Value('pending'),
        retryCount: Value(0),
        lastError: Value(null),
        nextRetryAt: Value(null),
      ),
    );
  }

  Future<int> resetInFlightToPending() {
    return (_db.update(
      _db.outboxItems,
    )..where((item) => item.status.equals('in_flight'))).write(
      const OutboxItemsCompanion(
        status: Value('pending'),
        nextRetryAt: Value(null),
      ),
    );
  }

  Future<OutboxItem?> claimNextReadyOutboxItem(DateTime now) {
    return _db.transaction(() async {
      final rows =
          await (_db.select(_db.outboxItems)..orderBy([
                (item) => OrderingTerm.asc(item.createdAt),
                (item) => OrderingTerm.asc(item.id),
              ]))
              .get();
      final blockedEntities = <String>{};

      for (final row in rows) {
        final entityKey = '${row.entityType}\u0000${row.entityId}';
        final hasEarlierOperation = blockedEntities.contains(entityKey);
        blockedEntities.add(entityKey);
        if (hasEarlierOperation ||
            row.status != 'pending' ||
            (row.nextRetryAt != null && row.nextRetryAt!.isAfter(now))) {
          continue;
        }

        final updated =
            await (_db.update(_db.outboxItems)..where(
                  (item) =>
                      item.id.equals(row.id) & item.status.equals('pending'),
                ))
                .write(
                  const OutboxItemsCompanion(
                    status: Value('in_flight'),
                    nextRetryAt: Value(null),
                  ),
                );
        if (updated != 1) continue;

        return (_db.select(
          _db.outboxItems,
        )..where((item) => item.id.equals(row.id))).getSingle();
      }

      return null;
    });
  }

  Future<void> completeOutboxItem(
    OutboxItem item, {
    required int serverVersion,
    required DateTime serverUpdatedAt,
  }) async {
    await _db.transaction(() async {
      final updatedWorkOrder =
          await (_db.update(
            _db.workOrders,
          )..where((row) => row.id.equals(item.entityId))).write(
            WorkOrdersCompanion(
              serverVersion: Value(serverVersion),
              updatedAt: Value(serverUpdatedAt),
              syncState: const Value('synced'),
            ),
          );
      if (updatedWorkOrder != 1) {
        throw StateError(
          'Cannot complete missing work order: ${item.entityId}',
        );
      }

      final deletedOutboxRows = await (_db.delete(
        _db.outboxItems,
      )..where((row) => row.id.equals(item.id))).go();
      if (deletedOutboxRows != 1) {
        throw StateError('Cannot complete missing outbox item: ${item.id}');
      }
      final hasPendingWork =
          await (_db.select(_db.outboxItems)..where(
                (row) =>
                    row.entityType.equals(item.entityType) &
                    row.entityId.equals(item.entityId),
              ))
              .get();
      if (hasPendingWork.isNotEmpty) {
        if (item.op == 'create' || item.op == 'update') {
          for (final pendingItem in hasPendingWork) {
            if (pendingItem.status == 'pending' &&
                pendingItem.op == 'update' &&
                pendingItem.baseVersion == item.baseVersion) {
              await (_db.update(_db.outboxItems)..where(
                    (row) =>
                        row.id.equals(pendingItem.id) &
                        row.status.equals('pending') &
                        row.op.equals('update') &
                        row.baseVersion.equals(item.baseVersion),
                  ))
                  .write(
                    OutboxItemsCompanion(baseVersion: Value(serverVersion)),
                  );
            }
          }
        }
        await (_db.update(_db.workOrders)
              ..where((row) => row.id.equals(item.entityId)))
            .write(const WorkOrdersCompanion(syncState: Value('pending')));
      }
    });
  }

  Future<void> retryOutboxItem(
    OutboxItem item, {
    required int retryCount,
    required String message,
    required DateTime? nextRetryAt,
    required bool poison,
  }) async {
    final updated =
        await (_db.update(_db.outboxItems)..where(
              (row) => row.id.equals(item.id) & row.status.equals('in_flight'),
            ))
            .write(
              OutboxItemsCompanion(
                retryCount: Value(retryCount),
                lastError: Value(message),
                status: Value(poison ? 'poison' : 'pending'),
                nextRetryAt: Value(nextRetryAt),
              ),
            );
    if (updated != 1) {
      throw StateError(
        'Cannot update missing in-flight outbox item: ${item.id}',
      );
    }
  }

  Future<void> poisonOutboxItem(OutboxItem item, String message) async {
    final updated =
        await (_db.update(_db.outboxItems)..where(
              (row) => row.id.equals(item.id) & row.status.equals('in_flight'),
            ))
            .write(
              OutboxItemsCompanion(
                status: const Value('poison'),
                lastError: Value(message),
                nextRetryAt: const Value(null),
              ),
            );
    if (updated != 1) {
      throw StateError(
        'Cannot poison missing in-flight outbox item: ${item.id}',
      );
    }
  }

  Future<void> resolveOutboxConflict(
    OutboxItem item, {
    required Map<String, String> serverFields,
    required Set<String> serverChangedKeys,
    required DateTime serverUpdatedAt,
    required int serverVersion,
    required String Function() generateIdempotencyKey,
  }) async {
    await _db.transaction(() async {
      final localFields = Map<String, dynamic>.from(
        jsonDecode(item.changedFieldsJson) as Map<String, dynamic>,
      );
      const trackedFields = {'title', 'status', 'notes'};
      final overlappingKeys = localFields.keys
          .toSet()
          .intersection(serverChangedKeys)
          .union(localFields.keys.toSet().difference(trackedFields));
      for (final key in serverChangedKeys.union(
        localFields.keys.toSet().difference(trackedFields),
      )) {
        localFields.remove(key);
      }

      final workOrder = await (_db.select(
        _db.workOrders,
      )..where((row) => row.id.equals(item.entityId))).getSingleOrNull();
      if (workOrder == null) {
        throw StateError('Cannot resolve missing work order: ${item.entityId}');
      }

      final mergedFields = <String, String>{
        'title': workOrder.title,
        'status': workOrder.status,
        'notes': workOrder.notes,
        ...serverFields,
        for (final entry in localFields.entries)
          entry.key: entry.value as String,
      };
      final hasLocalChanges = localFields.isNotEmpty;
      final hasConflict =
          overlappingKeys.isNotEmpty ||
          serverChangedKeys.difference(trackedFields).isNotEmpty;
      if (!hasLocalChanges) {
        await (_db.delete(
          _db.outboxItems,
        )..where((row) => row.id.equals(item.id))).go();
      }
      final remainingOutboxItems =
          await (_db.select(_db.outboxItems)..where(
                (row) =>
                    row.entityType.equals(item.entityType) &
                    row.entityId.equals(item.entityId),
              ))
              .get();
      await (_db.update(
        _db.workOrders,
      )..where((row) => row.id.equals(item.entityId))).write(
        WorkOrdersCompanion(
          title: Value(mergedFields['title']!),
          status: Value(mergedFields['status']!),
          notes: Value(mergedFields['notes']!),
          serverVersion: Value(serverVersion),
          updatedAt: Value(serverUpdatedAt),
          syncState: Value(
            hasConflict
                ? 'conflict'
                : hasLocalChanges || remainingOutboxItems.isNotEmpty
                ? 'pending'
                : 'synced',
          ),
        ),
      );

      if (!hasLocalChanges) return;

      await (_db.update(
        _db.outboxItems,
      )..where((row) => row.id.equals(item.id))).write(
        OutboxItemsCompanion(
          idempotencyKey: Value(generateIdempotencyKey()),
          baseVersion: Value(serverVersion),
          changedFieldsJson: Value(jsonEncode(localFields)),
          status: const Value('pending'),
          retryCount: const Value(0),
          lastError: const Value(null),
          nextRetryAt: const Value(null),
        ),
      );
    });
  }
}

sealed class WorkOrderDelta {
  const WorkOrderDelta({required this.id, required this.serverVersion});

  final String id;
  final int serverVersion;
}

final class WorkOrderDeltaUpsert extends WorkOrderDelta {
  const WorkOrderDeltaUpsert({
    required super.id,
    required super.serverVersion,
    required this.title,
    required this.status,
    required this.notes,
    required this.updatedAt,
  });

  final String title;
  final String status;
  final String notes;
  final DateTime updatedAt;
}

final class WorkOrderDeltaTombstone extends WorkOrderDelta {
  const WorkOrderDeltaTombstone({
    required super.id,
    required super.serverVersion,
    required this.deletedAt,
  });

  final DateTime deletedAt;
}

DateTime _utcNow() => DateTime.now().toUtc();
