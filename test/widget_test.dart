import 'package:drift/native.dart';
import 'package:fieldsync/app/di.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/fake_sync_repository.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldsync/main.dart';

void main() {
  late FakeSyncRepository repository;

  setUp(() async {
    await getIt.reset();
    setupDi(database: AppDatabase(NativeDatabase.memory()));
    repository = FakeSyncRepository();
    await getIt.unregister<SyncRepository>();
    getIt.registerSingleton<SyncRepository>(repository);
  });

  tearDown(() async {
    await repository.dispose();
    await getIt.reset();
  });

  testWidgets('The text shows Syncing after tapping Sync now', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: MyHomePage(title: 'Field Sync Home Page')),
    );
    await tester.tap(find.text('Sync now'));
    await tester.pump();
    expect(find.text('Current status: Syncing'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Current status: Idle'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('shows reactive counts and retries poisoned outbox items', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: MyHomePage(title: 'Field Sync Home Page')),
    );
    await tester.pump();
    expect(find.text('Pending: 0'), findsOneWidget);
    expect(find.text('Conflicts: 0'), findsOneWidget);
    expect(find.text('Poisoned: 0'), findsOneWidget);
    expect(find.text('Retry failed'), findsNothing);

    repository.pushOutboxSummary(
      const OutboxSummary(pendingCount: 3, poisonCount: 2),
    );
    repository.pushConflictCount(1);
    await tester.pump();
    await tester.pump();

    expect(find.text('Pending: 3'), findsOneWidget);
    expect(find.text('Conflicts: 1'), findsOneWidget);
    expect(find.text('Poisoned: 2'), findsOneWidget);
    expect(find.text('Retry failed'), findsOneWidget);

    await tester.tap(find.text('Retry failed'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(repository.retryCalls, 1);
    expect(repository.syncCalls, 1);
    expect(find.text('Pending: 5'), findsOneWidget);
    expect(find.text('Poisoned: 0'), findsOneWidget);
    expect(find.text('Retry failed'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
