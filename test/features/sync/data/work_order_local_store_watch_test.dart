import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late WorkOrderLocalStore store;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 12, 25);
    store = WorkOrderLocalStore(db, now: () => now);
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'watches active work orders by updatedAt and reflects changes',
    () async {
      final olderId = await store.createOffline(title: 'Older', notes: '');
      now = now.add(const Duration(minutes: 1));
      final newerId = await store.createOffline(title: 'Newer', notes: '');

      final orders = StreamIterator(store.watchActiveWorkOrders());
      addTearDown(orders.cancel);

      expect(await orders.moveNext(), isTrue);
      expect(orders.current.map((order) => order.id), [newerId, olderId]);

      now = now.add(const Duration(minutes: 1));
      final insertedId = await store.createOffline(
        title: 'Inserted',
        notes: '',
      );
      expect(await orders.moveNext(), isTrue);
      expect(orders.current.map((order) => order.id), [
        insertedId,
        newerId,
        olderId,
      ]);

      now = now.add(const Duration(minutes: 1));
      await store.updateOffline(id: olderId, title: 'Updated older');
      expect(await orders.moveNext(), isTrue);
      expect(orders.current.map((order) => order.id), [
        olderId,
        insertedId,
        newerId,
      ]);
      expect(orders.current.first.title, 'Updated older');

      await (db.update(db.workOrders)..where((row) => row.id.equals(olderId)))
          .write(WorkOrdersCompanion(deletedAt: Value(now)));
      expect(await orders.moveNext(), isTrue);
      expect(orders.current.map((order) => order.id), [insertedId, newerId]);
    },
  );
}
