import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
import 'package:fieldsync/features/sync/domain/sync_status.dart';

abstract interface class SyncRepository {
  Stream<SyncStatus> watchStatus();
  Stream<OutboxSummary> watchOutboxSummary();
  Stream<int> watchConflictCount();
  Future<Result<void, Failure>> sync();
  Future<void> retryPoisonItems();
}
