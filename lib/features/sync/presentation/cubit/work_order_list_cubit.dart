import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:fieldsync/core/database/app_database.dart';
import 'package:fieldsync/features/sync/data/work_order_local_store.dart';

class WorkOrderListCubit extends Cubit<List<WorkOrder>> {
  WorkOrderListCubit(WorkOrderLocalStore store) : super(const []) {
    _subscription = store.watchActiveWorkOrders().listen(
      emit,
      onError: addError,
    );
  }

  late final StreamSubscription<List<WorkOrder>> _subscription;

  @override
  Future<void> close() async {
    await _subscription.cancel();
    await super.close();
  }
}
