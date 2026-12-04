import 'dart:async';

import 'package:drift/native.dart';
import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/sync/data/auth_realtime_coordinator.dart';
import 'package:fieldsync/features/sync/data/dio_work_order_pull_client.dart';
import 'package:fieldsync/features/sync/data/local_sync_repository.dart';
import 'package:fieldsync/features/sync/data/outbox_push_worker.dart';
import 'package:fieldsync/features/sync/data/realtime_sync_client.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:fieldsync/features/sync/domain/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sync applies all delta pages after draining pushes', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final store = WorkOrderLocalStore(db);
    final pullClient = _FakePullClient([
      const PullSuccess(items: [], nextSeq: 3, hasMore: true),
      const PullSuccess(items: [], nextSeq: 7, hasMore: false),
    ]);
    final repository = LocalSyncRepository(
      store,
      OutboxPushWorker(store, _SuccessfulPushClient()),
      pullClient: pullClient,
    );
    addTearDown(repository.dispose);

    expect(await repository.sync(), isA<Ok<void, Failure>>());
    expect(pullClient.afterSequences, [0, 3]);
    expect(await store.getLastSequence(), 7);
  });

  test(
    'stops pagination when a hasMore page does not advance the cursor',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = WorkOrderLocalStore(db);
      final pullClient = _FakePullClient([
        const PullSuccess(items: [], nextSeq: 0, hasMore: true),
      ]);
      final repository = LocalSyncRepository(
        store,
        OutboxPushWorker(store, _SuccessfulPushClient()),
        pullClient: pullClient,
      );
      addTearDown(repository.dispose);

      expect(await repository.sync(), isA<Ok<void, Failure>>());
      expect(pullClient.afterSequences, [0]);
    },
  );

  test('pull errors emit SyncFailed and return a failure', () async {
    for (final outcome in <PullOutcome>[
      const PullTransientError('offline'),
      const PullPermanentError('rejected'),
    ]) {
      await _expectPullFailure(outcome);
    }
  });

  test('auth coordinator starts and stops realtime as auth changes', () async {
    final authState = AuthState();
    final transport = _FakeRealtimeTransport();
    final client = RealtimeSyncClient(
      transport: transport,
      onSyncNeeded: () async {},
      delay: (_) => Completer<void>().future,
    );
    final coordinator = AuthRealtimeCoordinator(
      authState: authState,
      realtimeSyncClient: client,
    );

    expect(transport.connectCount, 0);
    authState.markAuthenticated();
    expect(transport.connectCount, 1);
    await Future<void>.delayed(Duration.zero);
    authState.markUnauthenticated();
    await Future<void>.delayed(Duration.zero);
    final disconnectCount = transport.disconnectCount;
    expect(disconnectCount, 1);
    await coordinator.dispose();
    final disposedDisconnectCount = transport.disconnectCount;
    expect(disposedDisconnectCount, disconnectCount + 1);

    authState.markAuthenticated();
    expect(transport.connectCount, 1);
    expect(transport.disconnectCount, disposedDisconnectCount);
    authState.dispose();
  });
}

Future<void> _expectPullFailure(PullOutcome outcome) async {
  final db = AppDatabase(NativeDatabase.memory());
  final store = WorkOrderLocalStore(db);
  final repository = LocalSyncRepository(
    store,
    OutboxPushWorker(store, _SuccessfulPushClient()),
    pullClient: _FakePullClient([outcome]),
  );
  final statuses = StreamIterator(repository.watchStatus());
  try {
    final syncing = statuses.moveNext();
    final result = await repository.sync();

    expect(await syncing, isTrue);
    expect(result, isA<Err<void, Failure>>());
    expect(await statuses.moveNext(), isTrue);
    expect(statuses.current, isA<SyncFailed>());
  } finally {
    await statuses.cancel();
    await repository.dispose();
    await db.close();
  }
}

final class _FakePullClient implements WorkOrderPullClient {
  _FakePullClient(this._outcomes);

  final List<PullOutcome> _outcomes;
  final afterSequences = <int>[];

  @override
  Future<PullOutcome> pull({required int afterSeq, int limit = 100}) async {
    afterSequences.add(afterSeq);
    if (_outcomes.isEmpty) throw StateError('No pull outcome scripted');
    return _outcomes.removeAt(0);
  }
}

final class _SuccessfulPushClient implements WorkOrderPushClient {
  @override
  Future<PushOutcome> push(OutboxItem item) async =>
      PushSuccess(serverVersion: 1, serverUpdatedAt: DateTime.utc(2026, 12, 4));
}

final class _FakeRealtimeTransport implements RealtimeTransport {
  StreamController<RealtimeHint>? _hints;
  int connectCount = 0;
  int disconnectCount = 0;

  @override
  Future<Stream<RealtimeHint>> connect() async {
    connectCount++;
    final hints = StreamController<RealtimeHint>.broadcast();
    _hints = hints;
    return hints.stream;
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
    final hints = _hints;
    _hints = null;
    if (hints != null && !hints.isClosed) await hints.close();
  }
}
