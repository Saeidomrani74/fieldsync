import 'dart:async';

import 'package:drift/native.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/sync/data/local_sync_repository.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:fieldsync/features/sync/domain/sync_status.dart';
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

  test('sync drains outbox and emits syncing then idle', () async {
    await store.createOffline(title: 'Inspect pump', notes: '');
    final repository = LocalSyncRepository(
      store,
      OutboxPushWorker(
        store,
        _CallbackPushClient((_) async {
          return PushSuccess(
            serverVersion: 1,
            serverUpdatedAt: DateTime.utc(2026, 12, 4),
          );
        }),
      ),
    );
    addTearDown(repository.dispose);
    final statuses = StreamIterator(repository.watchStatus());
    final syncingStatus = statuses.moveNext();

    final syncResult = repository.sync();
    expect(await syncingStatus, isTrue);
    expect(statuses.current, const SyncSyncing());
    expect(await syncResult, isA<Ok<void, Failure>>());
    expect(await statuses.moveNext(), isTrue);
    expect(statuses.current, const SyncIdle());
    expect(await db.select(db.outboxItems).get(), isEmpty);
    await statuses.cancel();
  });

  test('worker errors return failure and emit SyncFailed', () async {
    await store.createOffline(title: 'Inspect pump', notes: '');
    final repository = LocalSyncRepository(
      store,
      OutboxPushWorker(
        store,
        _CallbackPushClient((_) async => throw StateError('push failed')),
      ),
    );
    addTearDown(repository.dispose);
    final statuses = StreamIterator(repository.watchStatus());
    final syncingStatus = statuses.moveNext();

    final result = await repository.sync();

    expect(result, isA<Err<void, Failure>>());
    expect(await syncingStatus, isTrue);
    expect(statuses.current, const SyncSyncing());
    expect(await statuses.moveNext(), isTrue);
    expect(statuses.current, const SyncFailed(UnknownFailure()));
    await statuses.cancel();
  });
}

final class _CallbackPushClient implements WorkOrderPushClient {
  _CallbackPushClient(this._push);

  final Future<PushOutcome> Function(OutboxItem item) _push;

  @override
  Future<PushOutcome> push(OutboxItem item) => _push(item);
}
