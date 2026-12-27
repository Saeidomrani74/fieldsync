import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late WorkOrderLocalStore store;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = WorkOrderLocalStore(db);
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'push success updates the work order and removes the outbox row',
    () async {
      final now = DateTime.utc(2026, 12, 4);
      await _seedWorkOrder(db, 'wo-1');
      final item = await _seedOutbox(db, entityId: 'wo-1');
      final client = FakePushClient([
        PushSuccess(
          serverVersion: 4,
          serverUpdatedAt: now.add(const Duration(minutes: 1)),
        ),
      ]);
      final worker = OutboxPushWorker(store, client, now: () => now);

      expect(await worker.drainOnce(), isTrue);
      expect(client.pushed.single.idempotencyKey, item.idempotencyKey);
      expect(await db.select(db.outboxItems).get(), isEmpty);
      final workOrder = await (db.select(
        db.workOrders,
      )..where((row) => row.id.equals('wo-1'))).getSingle();
      expect(workOrder.serverVersion, 4);
      expect(
        workOrder.updatedAt.isAtSameMomentAs(
          now.add(const Duration(minutes: 1)),
        ),
        isTrue,
      );
      expect(workOrder.syncState, 'synced');
    },
  );

  test('recovers in-flight rows before claiming a push', () async {
    await _seedWorkOrder(db, 'wo-1');
    final item = await _seedOutbox(db, entityId: 'wo-1', status: 'in_flight');
    final client = FakePushClient([
      PushSuccess(serverVersion: 2, serverUpdatedAt: DateTime.utc(2026, 12, 4)),
    ]);
    final worker = OutboxPushWorker(store, client);

    expect(await worker.drainOnce(), isTrue);
    expect(client.pushed.single.id, item.id);
    expect(await db.select(db.outboxItems).get(), isEmpty);
  });

  test('create ack bumps all stale pending update base versions', () async {
    await _seedWorkOrder(db, 'wo-create');
    final createItem = await _seedOutbox(
      db,
      entityId: 'wo-create',
      op: 'create',
      baseVersion: 0,
    );
    final firstUpdate = await _seedOutbox(
      db,
      entityId: 'wo-create',
      baseVersion: 0,
    );
    final secondUpdate = await _seedOutbox(
      db,
      entityId: 'wo-create',
      baseVersion: 0,
    );
    final currentVersionUpdate = await _seedOutbox(
      db,
      entityId: 'wo-create',
      baseVersion: 3,
    );

    await store.completeOutboxItem(
      createItem,
      serverVersion: 4,
      serverUpdatedAt: DateTime.utc(2026, 12, 4),
    );

    final updates = await (db.select(
      db.outboxItems,
    )..where((row) => row.entityId.equals('wo-create'))).get();
    expect(
      updates
          .where((row) => row.id == firstUpdate.id || row.id == secondUpdate.id)
          .map((row) => row.baseVersion),
      [4, 4],
    );
    expect(
      updates
          .singleWhere((row) => row.id == currentVersionUpdate.id)
          .baseVersion,
      3,
    );
  });

  test('create ack leaves in-flight and non-update rows unchanged', () async {
    await _seedWorkOrder(db, 'wo-create');
    final createItem = await _seedOutbox(
      db,
      entityId: 'wo-create',
      op: 'create',
      baseVersion: 0,
    );
    final inFlightUpdate = await _seedOutbox(
      db,
      entityId: 'wo-create',
      status: 'in_flight',
      baseVersion: 0,
    );
    final pendingDelete = await _seedOutbox(
      db,
      entityId: 'wo-create',
      op: 'delete',
      baseVersion: 0,
    );

    await store.completeOutboxItem(
      createItem,
      serverVersion: 4,
      serverUpdatedAt: DateTime.utc(2026, 12, 4),
    );

    final updates = await (db.select(
      db.outboxItems,
    )..where((row) => row.entityId.equals('wo-create'))).get();
    expect(
      updates.singleWhere((row) => row.id == inFlightUpdate.id).baseVersion,
      0,
    );
    expect(
      updates.singleWhere((row) => row.id == pendingDelete.id).baseVersion,
      0,
    );
  });

  test('update ack bumps matching pending updates only', () async {
    await _seedWorkOrder(db, 'wo-update');
    final updateItem = await _seedOutbox(
      db,
      entityId: 'wo-update',
      baseVersion: 1,
    );
    final pendingUpdate = await _seedOutbox(
      db,
      entityId: 'wo-update',
      baseVersion: 1,
    );
    final inFlightUpdate = await _seedOutbox(
      db,
      entityId: 'wo-update',
      status: 'in_flight',
      baseVersion: 1,
    );
    final differentBaseUpdate = await _seedOutbox(
      db,
      entityId: 'wo-update',
      baseVersion: 0,
    );

    await store.completeOutboxItem(
      updateItem,
      serverVersion: 2,
      serverUpdatedAt: DateTime.utc(2026, 12, 4),
    );

    final updates = await (db.select(
      db.outboxItems,
    )..where((row) => row.entityId.equals('wo-update'))).get();
    expect(
      updates.singleWhere((row) => row.id == pendingUpdate.id).baseVersion,
      2,
    );
    expect(
      updates.singleWhere((row) => row.id == inFlightUpdate.id).baseVersion,
      1,
    );
    expect(
      updates
          .singleWhere((row) => row.id == differentBaseUpdate.id)
          .baseVersion,
      0,
    );
  });

  test('chained update acks advance the next update base version', () async {
    await _seedWorkOrder(db, 'wo-chain');
    final firstUpdate = await _seedOutbox(
      db,
      entityId: 'wo-chain',
      baseVersion: 1,
    );
    await _seedOutbox(db, entityId: 'wo-chain', baseVersion: 1);
    final thirdUpdate = await _seedOutbox(
      db,
      entityId: 'wo-chain',
      baseVersion: 1,
    );

    await store.completeOutboxItem(
      firstUpdate,
      serverVersion: 2,
      serverUpdatedAt: DateTime.utc(2026, 12, 4),
    );

    var pending = await (db.select(
      db.outboxItems,
    )..where((row) => row.entityId.equals('wo-chain'))).get();
    final secondUpdate = pending.singleWhere((row) => row.id != thirdUpdate.id);
    expect(secondUpdate.baseVersion, 2);
    expect(
      pending.singleWhere((row) => row.id == thirdUpdate.id).baseVersion,
      2,
    );

    await store.completeOutboxItem(
      secondUpdate,
      serverVersion: 3,
      serverUpdatedAt: DateTime.utc(2026, 12, 4, 0, 1),
    );

    pending = await (db.select(
      db.outboxItems,
    )..where((row) => row.entityId.equals('wo-chain'))).get();
    expect(pending.single.id, thirdUpdate.id);
    expect(pending.single.baseVersion, 3);
  });

  test(
    'backs off to poison at retry cap and poisons permanent failures',
    () async {
      var now = DateTime.utc(2026, 12, 4);
      await _seedWorkOrder(db, 'wo-retry');
      await _seedWorkOrder(db, 'wo-permanent');
      final retryItem = await _seedOutbox(db, entityId: 'wo-retry');
      final permanentItem = await _seedOutbox(db, entityId: 'wo-permanent');
      final client = FakePushClient([
        for (var i = 0; i < 5; i++) const PushTransientError('offline'),
        const PushPermanentError('unprocessable'),
      ]);
      final worker = OutboxPushWorker(store, client, now: () => now);

      for (var retryCount = 1; retryCount <= 5; retryCount++) {
        expect(await worker.drainOnce(), isTrue);
        final row = await (db.select(
          db.outboxItems,
        )..where((item) => item.id.equals(retryItem.id))).getSingle();
        expect(row.retryCount, retryCount);
        expect(row.lastError, 'offline');
        if (retryCount < 5) {
          expect(row.status, 'pending');
          expect(
            row.nextRetryAt!.difference(now),
            Duration(seconds: 2 * (1 << (retryCount - 1))),
          );
          now = row.nextRetryAt!;
        } else {
          expect(row.status, 'poison');
          expect(row.nextRetryAt, equals(null));
        }
      }

      expect(await worker.drainOnce(), isTrue);
      final permanent = await (db.select(
        db.outboxItems,
      )..where((item) => item.id.equals(permanentItem.id))).getSingle();
      expect(permanent.status, 'poison');
      expect(permanent.lastError, 'unprocessable');
      expect(permanent.nextRetryAt, equals(null));
    },
  );

  test('does not push later rows for an entity before a delayed row', () async {
    var now = DateTime.utc(2026, 12, 4);
    await _seedWorkOrder(db, 'wo-1');
    await _seedWorkOrder(db, 'wo-2');
    final first = await _seedOutbox(db, entityId: 'wo-1');
    final second = await _seedOutbox(db, entityId: 'wo-1');
    final otherEntityItem = await _seedOutbox(db, entityId: 'wo-2');
    final client = FakePushClient([
      const PushTransientError('offline'),
      PushSuccess(serverVersion: 2, serverUpdatedAt: DateTime.utc(2026, 12, 4)),
    ]);
    final worker = OutboxPushWorker(store, client, now: () => now);

    expect(await worker.drainOnce(), isTrue);
    expect(client.pushed.single.id, first.id);
    expect(await worker.drainOnce(), isTrue);
    expect(client.pushed.last.entityId, 'wo-2');
    expect(await worker.drainOnce(), isFalse);
    expect(client.pushed.map((item) => item.id), [
      first.id,
      otherEntityItem.id,
    ]);
    expect((await db.select(db.outboxItems).get()).map((item) => item.id), [
      first.id,
      second.id,
    ]);
  });

  test(
    '409 drops overlapping fields and requeues independent local changes',
    () async {
      await _seedWorkOrder(db, 'wo-overlap', title: 'Local title');
      await _seedWorkOrder(db, 'wo-independent', notes: 'Local notes');
      final overlapItem = await _seedOutbox(
        db,
        entityId: 'wo-overlap',
        fields: {'title': 'Local title'},
      );
      final independentItem = await _seedOutbox(
        db,
        entityId: 'wo-independent',
        fields: {'notes': 'Local notes'},
      );
      final client = FakePushClient([
        PushConflict(
          serverVersion: 5,
          serverFields: {'title': 'Server title', 'status': 'closed'},
          serverChangedKeys: {'title', 'status'},
          serverUpdatedAt: DateTime.utc(2026, 12, 5),
        ),
        PushConflict(
          serverVersion: 8,
          serverFields: {'status': 'closed'},
          serverChangedKeys: {'status'},
          serverUpdatedAt: DateTime.utc(2026, 12, 6),
        ),
      ]);
      var key = 0;
      final worker = OutboxPushWorker(
        store,
        client,
        generateId: () => 'new-key-${key++}',
      );

      expect(await worker.drainOnce(), isTrue);
      final overlappedWorkOrder = await (db.select(
        db.workOrders,
      )..where((row) => row.id.equals('wo-overlap'))).getSingle();
      expect(overlappedWorkOrder.title, 'Server title');
      expect(overlappedWorkOrder.status, 'closed');
      expect(overlappedWorkOrder.serverVersion, 5);
      expect(overlappedWorkOrder.syncState, 'conflict');
      expect(
        await (db.select(
          db.outboxItems,
        )..where((row) => row.id.equals(overlapItem.id))).getSingleOrNull(),
        equals(null),
      );

      expect(await worker.drainOnce(), isTrue);
      final independentWorkOrder = await (db.select(
        db.workOrders,
      )..where((row) => row.id.equals('wo-independent'))).getSingle();
      final requeued = await (db.select(
        db.outboxItems,
      )..where((row) => row.id.equals(independentItem.id))).getSingle();
      expect(independentWorkOrder.status, 'closed');
      expect(independentWorkOrder.notes, 'Local notes');
      expect(independentWorkOrder.serverVersion, 8);
      expect(independentWorkOrder.syncState, 'pending');
      expect(requeued.baseVersion, 8);
      expect(requeued.idempotencyKey, 'new-key-0');
      expect(requeued.retryCount, 0);
      expect(requeued.nextRetryAt, equals(null));
      expect(requeued.status, 'pending');
      expect(requeued.changedFieldsJson, '{"notes":"Local notes"}');
    },
  );

  test(
    '409 with no local changes preserves pending state for later rows',
    () async {
      await _seedWorkOrder(db, 'wo-1');
      final conflictItem = await _seedOutbox(db, entityId: 'wo-1', fields: {});
      final laterItem = await _seedOutbox(
        db,
        entityId: 'wo-1',
        fields: {'notes': 'Later local notes'},
      );
      final worker = OutboxPushWorker(
        store,
        FakePushClient([
          PushConflict(
            serverVersion: 3,
            serverFields: {'status': 'closed'},
            serverChangedKeys: const {},
            serverUpdatedAt: DateTime.utc(2026, 12, 5),
          ),
        ]),
      );

      expect(await worker.drainOnce(), isTrue);
      final workOrder = await (db.select(
        db.workOrders,
      )..where((row) => row.id.equals('wo-1'))).getSingle();
      final outboxItems = await (db.select(
        db.outboxItems,
      )..where((row) => row.entityId.equals('wo-1'))).get();
      expect(workOrder.status, 'closed');
      expect(workOrder.syncState, 'pending');
      expect(outboxItems.map((item) => item.id), [laterItem.id]);
      expect(
        outboxItems.map((item) => item.id),
        isNot(contains(conflictItem.id)),
      );
    },
  );
}

Future<void> _seedWorkOrder(
  AppDatabase db,
  String id, {
  String title = 'Original title',
  String status = 'open',
  String notes = 'Original notes',
}) async {
  await db
      .into(db.workOrders)
      .insert(
        WorkOrdersCompanion.insert(
          id: id,
          title: title,
          status: status,
          notes: notes,
          updatedAt: DateTime.utc(2026, 12, 4),
        ),
      );
}

Future<OutboxItem> _seedOutbox(
  AppDatabase db, {
  required String entityId,
  Map<String, String> fields = const {'title': 'Changed title'},
  String status = 'pending',
  String op = 'update',
  int baseVersion = 1,
}) async {
  final existingItems = await db.select(db.outboxItems).get();
  final id = await db
      .into(db.outboxItems)
      .insert(
        OutboxItemsCompanion.insert(
          idempotencyKey: 'key-$entityId-${existingItems.length}',
          entityType: 'work_order',
          entityId: entityId,
          op: op,
          baseVersion: baseVersion,
          changedFieldsJson: jsonEncode(fields),
          status: Value(status),
          createdAt: DateTime.utc(2026, 12, 4),
        ),
      );
  return (db.select(
    db.outboxItems,
  )..where((item) => item.id.equals(id))).getSingle();
}

class FakePushClient implements WorkOrderPushClient {
  FakePushClient(this.outcomes);

  final List<PushOutcome> outcomes;
  final pushed = <OutboxItem>[];

  @override
  Future<PushOutcome> push(OutboxItem item) async {
    pushed.add(item);
    return outcomes.removeAt(0);
  }
}
