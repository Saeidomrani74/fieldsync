import 'dart:async';

import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
import 'package:fieldsync/features/sync/domain/sync_status.dart';

final class FakeSyncRepository implements SyncRepository {
  FakeSyncRepository({this.syncResult = const Ok(null)});

  final Result<void, Failure> syncResult;
  final _controller = StreamController<SyncStatus>.broadcast();
  final _outboxController = StreamController<OutboxSummary>.broadcast();
  final _conflictController = StreamController<int>.broadcast();
  OutboxSummary _outboxSummary = const OutboxSummary(
    pendingCount: 0,
    poisonCount: 0,
  );
  int _conflictCount = 0;

  int _watchCalls = 0;
  int _syncCalls = 0;
  int _retryCalls = 0;
  int get watchCalls => _watchCalls;
  int get syncCalls => _syncCalls;
  int get retryCalls => _retryCalls;

  bool get hasListeners => _controller.hasListener;

  @override
  Stream<SyncStatus> watchStatus() {
    _watchCalls++;
    return _controller.stream;
  }

  @override
  Stream<OutboxSummary> watchOutboxSummary() {
    return Stream<OutboxSummary>.multi((controller) {
      controller.add(_outboxSummary);
      final subscription = _outboxController.stream.listen(controller.add);
      controller.onCancel = subscription.cancel;
    });
  }

  @override
  Stream<int> watchConflictCount() {
    return Stream<int>.multi((controller) {
      controller.add(_conflictCount);
      final subscription = _conflictController.stream.listen(controller.add);
      controller.onCancel = subscription.cancel;
    });
  }

  @override
  Future<Result<void, Failure>> sync() async {
    _syncCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return syncResult;
  }

  @override
  Future<void> retryPoisonItems() async {
    _retryCalls++;
    _outboxSummary = OutboxSummary(
      pendingCount: _outboxSummary.pendingCount + _outboxSummary.poisonCount,
      poisonCount: 0,
    );
    _outboxController.add(_outboxSummary);
  }

  void push(SyncStatus status) {
    _controller.add(status);
  }

  void pushOutboxSummary(OutboxSummary summary) {
    _outboxSummary = summary;
    _outboxController.add(summary);
  }

  void pushConflictCount(int count) {
    _conflictCount = count;
    _conflictController.add(count);
  }

  Future<void> dispose() async {
    await Future.wait([
      _controller.close(),
      _outboxController.close(),
      _conflictController.close(),
    ]);
  }
}
