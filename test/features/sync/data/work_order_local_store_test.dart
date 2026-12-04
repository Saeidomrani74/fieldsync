import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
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
}
