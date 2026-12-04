import 'package:equatable/equatable.dart';
import 'package:fieldsync/features/sync/domain/sync_status.dart';

final class SyncState extends Equatable {
  const SyncState({
    this.status = const SyncIdle(),
    this.pendingCount = 0,
    this.poisonCount = 0,
    this.conflictCount = 0,
  });

  final SyncStatus status;
  final int pendingCount;
  final int poisonCount;
  final int conflictCount;

  SyncState copyWith({
    SyncStatus? status,
    int? pendingCount,
    int? poisonCount,
    int? conflictCount,
  }) {
    return SyncState(
      status: status ?? this.status,
      pendingCount: pendingCount ?? this.pendingCount,
      poisonCount: poisonCount ?? this.poisonCount,
      conflictCount: conflictCount ?? this.conflictCount,
    );
  }

  @override
  List<Object?> get props => [status, pendingCount, poisonCount, conflictCount];
}
