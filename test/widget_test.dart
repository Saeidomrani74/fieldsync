import 'dart:convert';

import 'package:drift/native.dart';
import 'package:fieldsync/app/di.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/fake_sync_repository.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';
import 'package:fieldsync/features/sync/domain/outbox_summary.dart';
import 'package:fieldsync/features/sync/domain/sync_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldsync/main.dart';

void main() {
  late FakeSyncRepository repository;
  late AppDatabase database;
  late WorkOrderLocalStore localStore;

  setUp(() async {
    await getIt.reset();
    database = AppDatabase(NativeDatabase.memory());
    setupDi(database: database);
    localStore = getIt<WorkOrderLocalStore>();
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
      MaterialApp(
        home: MyHomePage(title: 'Field Sync Home Page', localStore: localStore),
      ),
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
      MaterialApp(
        home: MyHomePage(title: 'Field Sync Home Page', localStore: localStore),
      ),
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

  testWidgets('creates and edits work orders through the form sheet', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MyHomePage(title: 'Field Sync Home Page', localStore: localStore),
      ),
    );

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Inspect pump');
    await tester.enterText(find.byType(TextFormField).at(1), 'Check pressure');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    var workOrder = (await database.select(database.workOrders).getSingle());
    expect(workOrder.title, 'Inspect pump');
    expect(workOrder.notes, 'Check pressure');
    expect(workOrder.status, 'open');
    var outbox = await database.select(database.outboxItems).getSingle();
    expect(outbox.op, 'create');

    await tester.tap(find.text('Inspect pump'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Inspect motor');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'Pressure checked',
    );
    await tester.tap(find.text('open').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('done').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    workOrder = (await database.select(database.workOrders).getSingle());
    expect(workOrder.title, 'Inspect motor');
    expect(workOrder.notes, 'Pressure checked');
    expect(workOrder.status, 'done');
    final outboxItems = await database.select(database.outboxItems).get();
    expect(outboxItems, hasLength(1));
    expect(outboxItems.single.op, 'create');
    expect(jsonDecode(outboxItems.single.changedFieldsJson), {
      'title': 'Inspect motor',
      'status': 'done',
      'notes': 'Pressure checked',
    });

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
