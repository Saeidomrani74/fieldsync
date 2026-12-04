import 'dart:async';

import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/sync/data/dio_work_order_pull_client.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';
import 'package:fieldsync/features/sync/domain/sync_status.dart';

final class LocalSyncRepository implements SyncRepository {
  LocalSyncRepository(this._store, this._worker, {this.pullClient});

  final WorkOrderLocalStore _store;
  final OutboxPushWorker _worker;
  final WorkOrderPullClient? pullClient;
  final StreamController<SyncStatus> _statusController =
      StreamController<SyncStatus>.broadcast();

  @override
  Stream<SyncStatus> watchStatus() => _statusController.stream;

  @override
  Stream<OutboxSummary> watchOutboxSummary() => _store.watchOutboxSummary();

  @override
  Stream<int> watchConflictCount() => _store.watchConflictCount();

  @override
  Future<Result<void, Failure>> sync() async {
    _statusController.add(const SyncSyncing());
    try {
      while (await _worker.drainOnce()) {}
      final client = pullClient;
      while (client != null) {
        final afterSeq = await _store.getLastSequence();
        final outcome = await client.pull(afterSeq: afterSeq);
        var shouldContinuePulling = false;
        switch (outcome) {
          case PullSuccess():
            await _store.applyDeltaPage(
              changes: outcome.items,
              newLastSequence: outcome.nextSeq,
            );
            shouldContinuePulling =
                outcome.hasMore && outcome.nextSeq > afterSeq;
          case PullTransientError():
            const failure = NetworkFailure();
            _statusController.add(const SyncFailed(failure));
            return const Err<void, Failure>(failure);
          case PullPermanentError():
            const failure = UnknownFailure();
            _statusController.add(const SyncFailed(failure));
            return const Err<void, Failure>(failure);
        }
        if (!shouldContinuePulling) break;
      }
      _statusController.add(const SyncIdle());
      return const Ok<void, Failure>(null);
    } on Object {
      const failure = UnknownFailure();
      _statusController.add(const SyncFailed(failure));
      return const Err<void, Failure>(failure);
    }
  }

  @override
  Future<void> retryPoisonItems() async {
    await _store.requeuePoisonItems();
  }

  Future<void> dispose() => _statusController.close();
}
