import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';
import 'package:fieldsync/features/sync/domain/sync_status.dart';
import 'package:fieldsync/features/sync/presentation/bloc/sync_event.dart';
import 'package:fieldsync/features/sync/presentation/bloc/sync_state.dart';

class SyncStatusBloc extends Bloc<SyncEvent, SyncState> {
  final SyncRepository _repository;

  SyncStatusBloc({required this._repository}) : super(const SyncState()) {
    on<WatchStarted>((event, emit) async {
      await Future.wait([
        emit.onEach<SyncStatus>(
          _repository.watchStatus(),
          onData: (data) {
            if (state.status != data) emit(state.copyWith(status: data));
          },
        ),
        emit.onEach(
          _repository.watchOutboxSummary(),
          onData: (data) {
            if (state.pendingCount != data.pendingCount ||
                state.poisonCount != data.poisonCount) {
              emit(
                state.copyWith(
                  pendingCount: data.pendingCount,
                  poisonCount: data.poisonCount,
                ),
              );
            }
          },
        ),
        emit.onEach<int>(
          _repository.watchConflictCount(),
          onData: (data) {
            if (state.conflictCount != data) {
              emit(state.copyWith(conflictCount: data));
            }
          },
        ),
      ]);
    }, transformer: restartable());

    on<SyncRequested>((event, emit) async {
      await _sync(emit);
    }, transformer: droppable());

    on<RetryPoisonItemsRequested>((event, emit) async {
      try {
        await _repository.retryPoisonItems();
      } on Object {
        emit(state.copyWith(status: const SyncFailed(UnknownFailure())));
        return;
      }
      await _sync(emit);
    }, transformer: droppable());
  }

  Future<void> _sync(Emitter<SyncState> emit) async {
    emit(state.copyWith(status: const SyncSyncing()));
    final result = await _repository.sync();
    switch (result) {
      case Ok():
        emit(state.copyWith(status: const SyncIdle()));
      case Err(:final error):
        emit(state.copyWith(status: SyncFailed(error)));
    }
  }
}
