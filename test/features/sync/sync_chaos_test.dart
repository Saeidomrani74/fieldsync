import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/sync/data/local_sync_repository.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'recovers, retries poison, resolves conflicts, and converges delta state',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      var now = DateTime.utc(2026, 12, 4);
      final store = WorkOrderLocalStore(db, now: () => now);
      final client = ScriptedChaoticPushClient([
        _success(),
        _success(),
        for (var attempt = 0; attempt < OutboxPushWorker.maxRetries; attempt++)
          const PushTransientError('temporary network failure'),
        _success(),
        _success(),
        PushConflict(
          serverVersion: 7,
          serverFields: {'title': 'Server title', 'status': 'closed'},
          serverChangedKeys: {'title', 'status'},
          serverUpdatedAt: DateTime.utc(2026, 12, 4, 1),
        ),
        _success(),
      ]);
      var generatedKey = 0;
      final worker = OutboxPushWorker(
        store,
        client,
        now: () => now,
        generateId: () => 'conflict-retry-${generatedKey++}',
      );
      final repository = LocalSyncRepository(store, worker);
      addTearDown(repository.dispose);

      await _seedWorkOrder(db, 'crash-recovery');
      final recoveredFirst = await _seedOutbox(
        db,
        idempotencyKey: 'crash-first',
        entityId: 'crash-recovery',
        createdAt: now,
        status: 'in_flight',
      );
      final recoveredSecond = await _seedOutbox(
        db,
        idempotencyKey: 'crash-second',
        entityId: 'crash-recovery',
        createdAt: now.add(const Duration(seconds: 1)),
      );

      expect(await repository.sync(), isA<Ok<void, Failure>>());
      expect(client.pushed.map((item) => item.id), [
        recoveredFirst.id,
        recoveredSecond.id,
      ], reason: 'startup recovery must preserve per-entity FIFO order');
      expect(await db.select(db.outboxItems).get(), isEmpty);

      await _seedWorkOrder(db, 'transient-retry');
      final transientItem = await _seedOutbox(
        db,
        idempotencyKey: 'transient-item',
        entityId: 'transient-retry',
        createdAt: now,
      );
      OutboxItem? transientRow;
      for (var attempt = 0; attempt < OutboxPushWorker.maxRetries; attempt++) {
        expect(await repository.sync(), isA<Ok<void, Failure>>());
        transientRow = await (db.select(
          db.outboxItems,
        )..where((item) => item.id.equals(transientItem.id))).getSingle();
        if (attempt < OutboxPushWorker.maxRetries - 1) {
          expect(transientRow.status, 'pending');
          now = transientRow.nextRetryAt!;
        }
      }
      expect(transientRow!.status, 'poison');
      expect(
        await repository.watchOutboxSummary().first,
        const OutboxSummary(pendingCount: 0, poisonCount: 1),
      );

      await repository.retryPoisonItems();
      expect(await repository.sync(), isA<Ok<void, Failure>>());
      expect(
        await repository.watchOutboxSummary().first,
        const OutboxSummary(pendingCount: 0, poisonCount: 0),
      );
      expect(
        await (db.select(
          db.outboxItems,
        )..where((item) => item.id.equals(transientItem.id))).getSingleOrNull(),
        equals(null),
      );

      final conflictWorkOrderId = await store.createOffline(
        title: 'Local title',
        notes: 'Original notes',
      );
      expect(await repository.sync(), isA<Ok<void, Failure>>());
      await store.updateOffline(
        id: conflictWorkOrderId,
        title: 'Local title edit',
        notes: 'Disjoint local notes',
      );
      final conflictItem =
          (await (db.select(db.outboxItems)
                ..where((item) => item.entityId.equals(conflictWorkOrderId)))
              .getSingle());

      expect(await worker.drainOnce(), isTrue);
      final mergedWorkOrder = await (db.select(
        db.workOrders,
      )..where((row) => row.id.equals(conflictWorkOrderId))).getSingle();
      expect(mergedWorkOrder.title, 'Server title');
      expect(mergedWorkOrder.status, 'closed');
      expect(mergedWorkOrder.notes, 'Disjoint local notes');
      expect(mergedWorkOrder.serverVersion, 7);
      expect(mergedWorkOrder.syncState, 'conflict');

      final requeuedConflict =
          await (db.select(db.outboxItems)
                ..where((item) => item.entityId.equals(conflictWorkOrderId)))
              .getSingle();
      expect(requeuedConflict.id, conflictItem.id);
      expect(requeuedConflict.idempotencyKey, 'conflict-retry-0');
      expect(requeuedConflict.status, 'pending');
      expect(requeuedConflict.baseVersion, 7);
      expect(jsonDecode(requeuedConflict.changedFieldsJson), {
        'notes': 'Disjoint local notes',
      });

      expect(await repository.sync(), isA<Ok<void, Failure>>());
      expect(
        await (db.select(
          db.outboxItems,
        )..where((item) => item.entityId.equals(conflictWorkOrderId))).get(),
        isEmpty,
      );
      expect(
        (await (db.select(
              db.workOrders,
            )..where((row) => row.id.equals(conflictWorkOrderId))).getSingle())
            .syncState,
        'synced',
      );

      final deltaTime = DateTime.utc(2026, 12, 5);
      await store.applyDeltaPage(
        changes: [
          WorkOrderDeltaUpsert(
            id: 'server-kept',
            title: 'Server active',
            status: 'open',
            notes: 'Current',
            serverVersion: 3,
            updatedAt: deltaTime,
          ),
          WorkOrderDeltaTombstone(
            id: 'server-deleted',
            serverVersion: 4,
            deletedAt: deltaTime,
          ),
          for (final id in [
            'crash-recovery',
            'transient-retry',
            conflictWorkOrderId,
          ])
            WorkOrderDeltaTombstone(
              id: id,
              serverVersion: 8,
              deletedAt: deltaTime,
            ),
        ],
        newLastSequence: 101,
      );

      final activeWorkOrders = await store.getActiveWorkOrders();
      expect(activeWorkOrders, hasLength(1));
      expect(activeWorkOrders.single.id, 'server-kept');
      expect(activeWorkOrders.single.title, 'Server active');
      expect(activeWorkOrders.single.serverVersion, 3);
      expect(activeWorkOrders.single.syncState, 'synced');
      expect(await store.getLastSequence(), 101);
      expect(
        await repository.watchOutboxSummary().first,
        const OutboxSummary(pendingCount: 0, poisonCount: 0),
      );
      expect(client.pushed.map((item) => item.entityId), [
        'crash-recovery',
        'crash-recovery',
        'transient-retry',
        'transient-retry',
        'transient-retry',
        'transient-retry',
        'transient-retry',
        'transient-retry',
        conflictWorkOrderId,
        conflictWorkOrderId,
        conflictWorkOrderId,
      ]);
    },
  );
}

PushSuccess _success() =>
    PushSuccess(serverVersion: 1, serverUpdatedAt: DateTime.utc(2026, 12, 4));

Future<void> _seedWorkOrder(AppDatabase db, String id) {
  return db
      .into(db.workOrders)
      .insert(
        WorkOrdersCompanion.insert(
          id: id,
          title: 'Local $id',
          status: 'open',
          notes: '',
          updatedAt: DateTime.utc(2026, 12, 4),
        ),
      );
}

Future<OutboxItem> _seedOutbox(
  AppDatabase db, {
  required String idempotencyKey,
  required String entityId,
  required DateTime createdAt,
  String status = 'pending',
}) async {
  final id = await db
      .into(db.outboxItems)
      .insert(
        OutboxItemsCompanion.insert(
          idempotencyKey: idempotencyKey,
          entityType: 'work_order',
          entityId: entityId,
          op: 'update',
          baseVersion: 0,
          changedFieldsJson: jsonEncode({'title': 'Local $entityId'}),
          status: Value(status),
          createdAt: createdAt,
        ),
      );
  return (db.select(
    db.outboxItems,
  )..where((item) => item.id.equals(id))).getSingle();
}

final class ScriptedChaoticPushClient implements WorkOrderPushClient {
  ScriptedChaoticPushClient(this._outcomes);

  final List<PushOutcome> _outcomes;
  final pushed = <OutboxItem>[];

  @override
  Future<PushOutcome> push(OutboxItem item) async {
    pushed.add(item);
    if (_outcomes.isEmpty) {
      throw StateError('No scripted push outcome left for ${item.id}');
    }
    return _outcomes.removeAt(0);
  }
}
