import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'app/auth_state.dart';
import 'app/di.dart';
import 'app/router.dart';
import 'core/database/app_database.dart';
import 'features/auth/presentation/bloc/login_bloc.dart';
import 'features/sync/data/work_order_local_store.dart';
import 'features/sync/domain/sync_repository.dart';
import 'features/sync/presentation/bloc/sync_event.dart';
import 'features/sync/presentation/bloc/sync_state.dart';
import 'features/sync/presentation/bloc/sync_status_bloc.dart';
import 'features/sync/presentation/bloc/sync_status_text.dart';
import 'features/sync/presentation/cubit/work_order_list_cubit.dart';
import 'features/sync/presentation/widgets/work_order_form_sheet.dart';

const _ink = Color(0xFF172B27);
const _green = Color(0xFF24745D);
const _muted = Color(0xFF71817B);
const _canvas = Color(0xFFF4F7F5);

void main() {
  setupDi();
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final AuthState _authState = getIt<AuthState>();
  late final GoRouter _router = createAppRouter(
    authState: _authState,
    createLoginBloc: () => getIt<LoginBloc>(param1: _authState),
    home: MyHomePage(
      title: 'Field Sync Home Page',
      localStore: getIt<WorkOrderLocalStore>(),
    ),
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'FieldSync',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _green,
          brightness: Brightness.light,
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: _canvas,
        appBarTheme: const AppBarTheme(
          backgroundColor: _canvas,
          foregroundColor: _ink,
          elevation: 0,
          centerTitle: false,
        ),
        textTheme: const TextTheme(
          headlineSmall: TextStyle(
            color: _ink,
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
          ),
          titleLarge: TextStyle(
            color: _ink,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.35,
          ),
          titleMedium: TextStyle(
            color: _ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          bodyMedium: TextStyle(color: _muted, fontSize: 14, height: 1.45),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF5F7F6),
          labelStyle: const TextStyle(color: _muted),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFFE9EFEB)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: _green, width: 1.5),
          ),
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: Color(0xFFEAF0EC)),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: _green,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 52),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ),
      routerConfig: _router,
    );
  }
}

class MyHomePage extends StatelessWidget {
  const MyHomePage({super.key, required this.title, required this.localStore});

  final String title;
  final WorkOrderLocalStore localStore;

  Future<void> _openCreateForm(BuildContext context) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => WorkOrderFormSheet(
        isEdit: false,
        onSubmit: (data) => localStore.createOffline(
          title: data.title,
          notes: data.notes,
          status: data.status,
        ),
      ),
    );
  }

  Future<void> _openEditForm(BuildContext context, WorkOrder item) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => WorkOrderFormSheet(
        isEdit: true,
        initialTitle: item.title,
        initialNotes: item.notes,
        initialStatus: item.status,
        onSubmit: (data) => localStore.updateOffline(
          id: item.id,
          title: data.title,
          notes: data.notes,
          status: data.status,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: MultiBlocProvider(
          providers: [
            BlocProvider(
              create: (context) =>
                  SyncStatusBloc(repository: getIt<SyncRepository>())
                    ..add(const WatchStarted()),
            ),
            BlocProvider(create: (context) => WorkOrderListCubit(localStore)),
          ],
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DashboardHeader(title: title),
                const SizedBox(height: 22),
                const _SyncOverview(),
                const SizedBox(height: 16),
                const _MetricsRow(),
                const SizedBox(height: 25),
                BlocBuilder<WorkOrderListCubit, List<WorkOrder>>(
                  builder: (context, items) => Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Work orders',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      _CountPill(count: items.length),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: BlocBuilder<WorkOrderListCubit, List<WorkOrder>>(
                    builder: (context, items) {
                      if (items.isEmpty) return const _EmptyWorkOrders();
                      return ListView.separated(
                        padding: const EdgeInsets.only(bottom: 104),
                        itemCount: items.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final item = items[index];
                          return RepaintBoundary(
                            key: ValueKey(item.id),
                            child: _WorkOrderCard(
                              item: item,
                              onTap: () => _openEditForm(context, item),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openCreateForm(context),
        backgroundColor: _green,
        foregroundColor: Colors.white,
        elevation: 4,
        icon: const Icon(Icons.add_rounded),
        label: const Text('New work order'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }
}

class _DashboardHeader extends StatelessWidget {
  const _DashboardHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: title,
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFFE2F1EA),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.hub_rounded, color: _green, size: 25),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'FieldSync',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontSize: 21, letterSpacing: -0.6),
                ),
                const SizedBox(height: 2),
                Text(
                  'Your field operations, in sync',
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: const Color(0xFFEAF0EC)),
            ),
            child: const Icon(Icons.notifications_none_rounded, color: _ink),
          ),
        ],
      ),
    );
  }
}

class _SyncOverview extends StatelessWidget {
  const _SyncOverview();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF183D32), Color(0xFF276A52)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
            color: Color(0x252A674F),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.wifi_tethering_rounded,
                color: Color(0xFFB7E8C9),
              ),
              const SizedBox(width: 8),
              Text(
                'SYNC STATUS',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: const Color(0xFFB7E8C9),
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.4,
                ),
              ),
              const Spacer(),
              BlocSelector<SyncStatusBloc, SyncState, String>(
                selector: (state) => syncStatusText(state.status),
                builder: (context, status) => _StatusPill(status: status),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Stay up to date',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(color: Colors.white, fontSize: 22),
                    ),
                    const SizedBox(height: 5),
                    BlocSelector<SyncStatusBloc, SyncState, String>(
                      selector: (state) => syncStatusText(state.status),
                      builder: (context, status) => Text(
                        'Current status: $status',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: const Color(0xFFD0E4D9),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Builder(
                builder: (context) => FilledButton.icon(
                  onPressed: () =>
                      context.read<SyncStatusBloc>().add(const SyncRequested()),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF205A45),
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: const Text('Sync now'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final isSyncing = status == 'Syncing';
    final isProblem = status == 'Failed' || status == 'Offline';
    final dotColor = isProblem
        ? const Color(0xFFFFC078)
        : const Color(0xFF8BE0A7);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isSyncing)
            const SizedBox(
              width: 9,
              height: 9,
              child: CircularProgressIndicator(
                strokeWidth: 1.7,
                color: Color(0xFF8BE0A7),
              ),
            )
          else
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
          const SizedBox(width: 7),
          Text(
            status,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricsRow extends StatelessWidget {
  const _MetricsRow();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<SyncStatusBloc, SyncState, ({int p, int c, int x})>(
      selector: (state) =>
          (p: state.pendingCount, c: state.conflictCount, x: state.poisonCount),
      builder: (context, counts) => Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _MetricCard(
                  label: 'Pending',
                  count: counts.p,
                  icon: Icons.schedule_rounded,
                  tint: const Color(0xFFFFF1D9),
                  color: const Color(0xFFB77A1D),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _MetricCard(
                  label: 'Conflicts',
                  count: counts.c,
                  icon: Icons.compare_arrows_rounded,
                  tint: const Color(0xFFFCE9E4),
                  color: const Color(0xFFB85842),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _MetricCard(
                  label: 'Poisoned',
                  count: counts.x,
                  icon: Icons.error_outline_rounded,
                  tint: const Color(0xFFECE9F9),
                  color: const Color(0xFF6D5AA7),
                ),
              ),
            ],
          ),
          if (counts.x > 0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => context.read<SyncStatusBloc>().add(
                  const RetryPoisonItemsRequested(),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry failed'),
              ),
            ),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.count,
    required this.icon,
    required this.tint,
    required this.color,
  });

  final String label;
  final int count;
  final IconData icon;
  final Color tint;
  final Color color;
  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label: $count',
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 13, 8, 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFEAF0EC)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 29,
                      height: 29,
                      decoration: BoxDecoration(
                        color: tint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, size: 16, color: color),
                    ),
                    const Spacer(),
                    Text(
                      '$count',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontSize: 20, color: _ink),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '$label: $count',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFE7F1EB),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$count total',
        style: const TextStyle(
          color: _green,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _EmptyWorkOrders extends StatelessWidget {
  const _EmptyWorkOrders();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 82,
              height: 82,
              decoration: BoxDecoration(
                color: const Color(0xFFE6F1EA),
                borderRadius: BorderRadius.circular(28),
              ),
              child: const Icon(Icons.assignment_add, color: _green, size: 38),
            ),
            const SizedBox(height: 17),
            Text(
              'Nothing on the board yet',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontSize: 17),
            ),
            const SizedBox(height: 6),
            Text(
              'Create a work order to keep your team moving.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkOrderCard extends StatelessWidget {
  const _WorkOrderCard({required this.item, required this.onTap});

  final WorkOrder item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final statusColor = switch (item.status) {
      'done' => const Color(0xFF28765B),
      'in_progress' => const Color(0xFFB5791F),
      _ => const Color(0xFF60736B),
    };
    final statusLabel = switch (item.status) {
      'in_progress' => 'In progress',
      'done' => 'Completed',
      _ => 'Open',
    };
    final needsSync = item.syncState != 'synced';

    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF3ED),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  item.status == 'done'
                      ? Icons.task_alt_rounded
                      : Icons.assignment_outlined,
                  color: _green,
                  size: 22,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 5),
                    if (item.notes.isNotEmpty)
                      Text(
                        item.notes,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(fontSize: 12),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _WorkOrderTag(label: statusLabel, color: statusColor),
                        const SizedBox(width: 6),
                        _WorkOrderTag(
                          label: needsSync ? 'Waiting to sync' : 'Synced',
                          color: needsSync ? const Color(0xFFB5791F) : _green,
                          isSoft: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 5),
              const Icon(Icons.chevron_right_rounded, color: Color(0xFF9AA8A1)),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkOrderTag extends StatelessWidget {
  const _WorkOrderTag({
    required this.label,
    required this.color,
    this.isSoft = false,
  });

  final String label;
  final Color color;
  final bool isSoft;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isSoft
            ? color.withValues(alpha: 0.09)
            : color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
