import 'dart:async';

import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/features/sync/data/realtime_sync_client.dart';

final class AuthRealtimeCoordinator {
  AuthRealtimeCoordinator({
    required this._authState,
    required this._realtimeSyncClient,
  }) {
    _authState.addListener(_onAuthChanged);
    if (_authState.isAuthenticated) _realtimeSyncClient.start();
  }

  final AuthStateListenable _authState;
  final RealtimeSyncClient _realtimeSyncClient;

  void _onAuthChanged() {
    if (_authState.isAuthenticated) {
      _realtimeSyncClient.start();
    } else {
      unawaited(_realtimeSyncClient.stop());
    }
  }

  Future<void> dispose() async {
    _authState.removeListener(_onAuthChanged);
    await _realtimeSyncClient.stop();
  }
}
