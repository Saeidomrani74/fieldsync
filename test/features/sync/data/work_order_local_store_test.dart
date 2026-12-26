import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'createOffline persists the work order and its pending outbox item',
    () async {
      var id = 0;
      final store = WorkOrderLocalStore(
        db,
        generateId: () => 'id-${id++}',
        now: () => DateTime.utc(2026, 12, 4),
      );

      final workOrderId = await store.createOffline(
        title: 'Inspect pump',
        notes: 'Check the pressure',
      );
      final workOrder = await db.select(db.workOrders).getSingle();
      final outbox = await db.select(db.outboxItems).getSingle();

      expect(workOrderId, 'id-0');
      expect(workOrder.id, workOrderId);
      expect(workOrder.title, 'Inspect pump');
      expect(workOrder.status, 'open');
      expect(workOrder.notes, 'Check the pressure');
      expect(workOrder.serverVersion, 0);
      expect(workOrder.syncState, 'pending');
      expect(await db.select(db.outboxItems).get(), hasLength(1));
      expect(outbox.idempotencyKey, 'id-1');
      expect(outbox.entityType, 'work_order');
      expect(outbox.entityId, workOrderId);
      expect(outbox.op, 'create');
      expect(outbox.baseVersion, 0);
      expect(outbox.status, 'pending');
      expect(jsonDecode(outbox.changedFieldsJson), {
        'title': 'Inspect pump',
        'status': 'open',
        'notes': 'Check the pressure',
      });
    },
  );

  test('updateOffline records changed fields and skips no-op edits', () async {
    var id = 0;
    final store = WorkOrderLocalStore(
      db,
      generateId: () => 'id-${id++}',
      now: () => DateTime.utc(2026, 12, 4),
    );
    final workOrderId = await store.createOffline(
      title: 'Inspect pump',
      notes: 'Check the pressure',
    );
    await (db.update(db.outboxItems)..where((item) => item.op.equals('create')))
        .write(const OutboxItemsCompanion(status: Value('in_flight')));

    await store.updateOffline(id: workOrderId, notes: 'Pressure is normal');
    final update = (await db.select(db.outboxItems).get()).last;
    expect(jsonDecode(update.changedFieldsJson), {
      'notes': 'Pressure is normal',
    });
    expect(update.op, 'update');
    expect(update.baseVersion, 0);
    expect((await db.select(db.workOrders).getSingle()).syncState, 'pending');

    await store.updateOffline(
      id: workOrderId,
      title: 'Inspect pump',
      status: 'open',
      notes: 'Pressure is normal',
    );
    expect(await db.select(db.outboxItems).get(), hasLength(2));
  });

  test('updateOffline coalesces into a pending create outbox row', () async {
    var id = 0;
    final store = WorkOrderLocalStore(
      db,
      generateId: () => 'id-${id++}',
      now: () => DateTime.utc(2026, 12, 4),
    );
    final workOrderId = await store.createOffline(
      title: 'Initial title',
      notes: 'Initial notes',
      status: 'open',
    );

    await store.updateOffline(
      id: workOrderId,
      title: 'Updated title',
      status: 'in_progress',
    );

    final outbox = await db.select(db.outboxItems).get();
    expect(outbox, hasLength(1));
    expect(outbox.single.op, 'create');
    expect(outbox.single.status, 'pending');
    expect(outbox.single.baseVersion, 0);
    expect(jsonDecode(outbox.single.changedFieldsJson), {
      'title': 'Updated title',
      'status': 'in_progress',
      'notes': 'Initial notes',
    });
  });

  test(
    'updateOffline queues update when create outbox row is in_flight',
    () async {
      var id = 0;
      final store = WorkOrderLocalStore(
        db,
        generateId: () => 'id-${id++}',
        now: () => DateTime.utc(2026, 12, 4),
      );
      final workOrderId = await store.createOffline(
        title: 'Initial title',
        notes: 'Initial notes',
        status: 'open',
      );
      await (db.update(db.outboxItems)
            ..where((row) => row.entityId.equals(workOrderId)))
          .write(const OutboxItemsCompanion(status: Value('in_flight')));

      await store.updateOffline(id: workOrderId, title: 'Updated title');

      final outbox = await db.select(db.outboxItems).get();
      expect(outbox, hasLength(2));
      final createRow = outbox.singleWhere((row) => row.op == 'create');
      final updateRow = outbox.singleWhere((row) => row.op == 'update');

      expect(createRow.status, 'in_flight');
      expect(jsonDecode(createRow.changedFieldsJson), {
        'title': 'Initial title',
        'status': 'open',
        'notes': 'Initial notes',
      });
      expect(updateRow.status, 'pending');
      expect(jsonDecode(updateRow.changedFieldsJson), {
        'title': 'Updated title',
      });
    },
  );

  test('rolls back the entity update when outbox insertion fails', () async {
    final ids = ['work-order-1', 'duplicate-key'];
    final store = WorkOrderLocalStore(
      db,
      generateId: () => ids.isEmpty ? 'duplicate-key' : ids.removeAt(0),
      now: () => DateTime.utc(2026, 12, 4),
    );
    final workOrderId = await store.createOffline(
      title: 'Inspect pump',
      notes: 'Original notes',
    );
    await (db.update(db.outboxItems)..where((item) => item.op.equals('create')))
        .write(const OutboxItemsCompanion(status: Value('in_flight')));

    await expectLater(
      store.updateOffline(id: workOrderId, notes: 'Uncommitted notes'),
      throwsA(anything),
    );

    final workOrder = await db.select(db.workOrders).getSingle();
    expect(workOrder.notes, 'Original notes');
    expect(await db.select(db.outboxItems).get(), hasLength(1));
    expect(
      jsonDecode(
        (await db.select(db.outboxItems).getSingle()).changedFieldsJson,
      ),
      {'title': 'Inspect pump', 'status': 'open', 'notes': 'Original notes'},
    );
  });

  test('resets in-flight items and leaves poison items unchanged', () async {
    var id = 0;
    final store = WorkOrderLocalStore(
      db,
      generateId: () => 'id-${id++}',
      now: () => DateTime.utc(2026, 12, 4),
    );
    final workOrderId = await store.createOffline(
      title: 'Inspect pump',
      notes: 'Check the pressure',
    );
    await db
        .into(db.outboxItems)
        .insert(
          OutboxItemsCompanion.insert(
            idempotencyKey: 'poison-key',
            entityType: 'work_order',
            entityId: workOrderId,
            op: 'update',
            baseVersion: 0,
            changedFieldsJson: '{}',
            status: const Value('poison'),
            createdAt: DateTime.utc(2026, 12, 4),
          ),
        );
    await (db.update(db.outboxItems)
          ..where((item) => item.status.equals('pending')))
        .write(const OutboxItemsCompanion(status: Value('in_flight')));

    expect(await store.resetInFlightToPending(), 1);
    final items = await db.select(db.outboxItems).get();
    expect(items.map((item) => item.status), ['pending', 'poison']);
  });

  test(
    'watches outbox counts as pending items become poisoned and requeued',
    () async {
      final store = WorkOrderLocalStore(db);
      final summaryStream = StreamIterator(store.watchOutboxSummary());

      expect(await summaryStream.moveNext(), isTrue);
      expect(
        summaryStream.current,
        const OutboxSummary(pendingCount: 0, poisonCount: 0),
      );

      await db
          .into(db.outboxItems)
          .insert(
            OutboxItemsCompanion.insert(
              idempotencyKey: 'outbox-key',
              entityType: 'work_order',
              entityId: 'work-order-1',
              op: 'create',
              baseVersion: 0,
              changedFieldsJson: '{}',
              createdAt: DateTime.utc(2026, 12, 4),
            ),
          );
      expect(await summaryStream.moveNext(), isTrue);
      expect(
        summaryStream.current,
        const OutboxSummary(pendingCount: 1, poisonCount: 0),
      );

      await (db.update(db.outboxItems)
            ..where((item) => item.idempotencyKey.equals('outbox-key')))
          .write(const OutboxItemsCompanion(status: Value('poison')));
      expect(await summaryStream.moveNext(), isTrue);
      expect(
        summaryStream.current,
        const OutboxSummary(pendingCount: 0, poisonCount: 1),
      );

      expect(await store.requeuePoisonItems(), 1);
      expect(await summaryStream.moveNext(), isTrue);
      expect(
        summaryStream.current,
        const OutboxSummary(pendingCount: 1, poisonCount: 0),
      );
      await summaryStream.cancel();
    },
  );

  test('watches only active work orders marked as conflicted', () async {
    final store = WorkOrderLocalStore(db);
    final conflictStream = StreamIterator(store.watchConflictCount());

    expect(await conflictStream.moveNext(), isTrue);
    expect(conflictStream.current, 0);

    await store.applyDeltaPage(
      changes: [
        WorkOrderDeltaUpsert(
          id: 'work-order-1',
          title: 'Inspect pump',
          status: 'open',
          notes: '',
          serverVersion: 1,
          updatedAt: DateTime.utc(2026, 12, 4),
        ),
      ],
      newLastSequence: 1,
    );
    await (db.update(db.workOrders)
          ..where((row) => row.id.equals('work-order-1')))
        .write(const WorkOrdersCompanion(syncState: Value('conflict')));
    expect(await conflictStream.moveNext(), isTrue);
    expect(conflictStream.current, 1);

    await (db.update(
      db.workOrders,
    )..where((row) => row.id.equals('work-order-1'))).write(
      WorkOrdersCompanion(deletedAt: Value(DateTime.utc(2026, 12, 5))),
    );
    expect(await conflictStream.moveNext(), isTrue);
    expect(conflictStream.current, 0);
    await conflictStream.cancel();
  });

  test('applies delta upserts and advances the sync cursor', () async {
    final store = WorkOrderLocalStore(db);
    final updatedAt = DateTime.utc(2026, 12, 4);

    await store.applyDeltaPage(
      changes: [
        WorkOrderDeltaUpsert(
          id: 'work-order-1',
          title: 'Inspect pump',
          status: 'open',
          notes: 'Check the pressure',
          serverVersion: 3,
          updatedAt: updatedAt,
        ),
      ],
      newLastSequence: 12,
    );

    final workOrder = (await store.getActiveWorkOrders()).single;
    expect(workOrder.id, 'work-order-1');
    expect(workOrder.title, 'Inspect pump');
    expect(workOrder.serverVersion, 3);
    expect(workOrder.updatedAt.isAtSameMomentAs(updatedAt), isTrue);
    expect(workOrder.deletedAt, equals(null));
    expect(workOrder.syncState, 'synced');
    expect(await store.getLastSequence(), 12);
  });

  test('rejects a backward cursor without changing last_seq', () async {
    final store = WorkOrderLocalStore(db);
    await store.applyDeltaPage(changes: const [], newLastSequence: 12);

    await expectLater(
      store.applyDeltaPage(changes: const [], newLastSequence: 11),
      throwsA(isA<StateError>()),
    );

    expect(await store.getLastSequence(), 12);
  });

  test('tombstones are retained but hidden from active work orders', () async {
    final store = WorkOrderLocalStore(db);
    await store.applyDeltaPage(
      changes: [
        WorkOrderDeltaUpsert(
          id: 'work-order-1',
          title: 'Inspect pump',
          status: 'open',
          notes: 'Check the pressure',
          serverVersion: 3,
          updatedAt: DateTime.utc(2026, 12, 4),
        ),
      ],
      newLastSequence: 12,
    );
    final deletedAt = DateTime.utc(2026, 12, 5);

    await store.applyDeltaPage(
      changes: [
        WorkOrderDeltaTombstone(
          id: 'work-order-1',
          serverVersion: 4,
          deletedAt: deletedAt,
        ),
      ],
      newLastSequence: 13,
    );

    expect(await store.getActiveWorkOrders(), isEmpty);
    expect(
      (await db.select(db.workOrders).getSingle()).deletedAt!.isAtSameMomentAs(
        deletedAt,
      ),
      isTrue,
    );
    expect(await store.getLastSequence(), 13);
  });

  test(
    'rolls back delta changes and cursor when a page fails mid-apply',
    () async {
      final store = WorkOrderLocalStore(db);
      await store.applyDeltaPage(changes: const [], newLastSequence: 5);
      await db.customStatement('''
      CREATE TRIGGER reject_work_order_delta
      BEFORE INSERT ON work_orders
      WHEN NEW.id = 'work-order-fail'
      BEGIN
        SELECT RAISE(ABORT, 'forced delta failure');
      END
    ''');

      await expectLater(
        store.applyDeltaPage(
          changes: [
            WorkOrderDeltaUpsert(
              id: 'work-order-1',
              title: 'Inspect pump',
              status: 'open',
              notes: '',
              serverVersion: 1,
              updatedAt: DateTime.utc(2026, 12, 4),
            ),
            WorkOrderDeltaUpsert(
              id: 'work-order-fail',
              title: 'Fail',
              status: 'open',
              notes: '',
              serverVersion: 1,
              updatedAt: DateTime.utc(2026, 12, 4),
            ),
          ],
          newLastSequence: 7,
        ),
        throwsA(anything),
      );

      expect(await store.getActiveWorkOrders(), isEmpty);
      expect(await store.getLastSequence(), 5);
    },
  );
}
