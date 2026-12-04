import 'dart:async';
import 'dart:math' as math;

final class RealtimeHint {
  const RealtimeHint({this.latestSeq});

  final int? latestSeq;
}

abstract interface class RealtimeTransport {
  /// Connects and returns a stream that closes or errors on disconnect.
  Future<Stream<RealtimeHint>> connect();

  Future<void> disconnect();
}

typedef DelayFn = Future<void> Function(Duration duration);

final class RealtimeSyncClient {
  factory RealtimeSyncClient({
    required RealtimeTransport transport,
    required Future<void> Function() onSyncNeeded,
    DelayFn? delay,
    Duration baseDelay = const Duration(seconds: 1),
    Duration maxDelay = const Duration(seconds: 30),
  }) => RealtimeSyncClient._(
    transport: transport,
    onSyncNeeded: onSyncNeeded,
    delay: delay,
    baseDelay: baseDelay,
    maxDelay: maxDelay,
  );

  RealtimeSyncClient._({
    required this._transport,
    required this._onSyncNeeded,
    DelayFn? delay,
    this.baseDelay = const Duration(seconds: 1),
    this.maxDelay = const Duration(seconds: 30),
  }) : _delay = delay ?? Future<void>.delayed;

  final RealtimeTransport _transport;
  final Future<void> Function() _onSyncNeeded;
  final DelayFn _delay;
  final Duration baseDelay;
  final Duration maxDelay;

  bool _running = false;
  int _generation = 0;
  bool _isPulling = false;
  bool _pendingPull = false;
  StreamSubscription<RealtimeHint>? _subscription;
  Completer<void>? _connectionDone;

  void start() {
    if (_running) return;
    _running = true;
    final generation = ++_generation;
    unawaited(_runLoop(generation));
  }

  Future<void> stop() async {
    _running = false;
    _generation++;
    _pendingPull = false;
    final done = _connectionDone;
    _connectionDone = null;
    if (done != null && !done.isCompleted) done.complete();
    await _subscription?.cancel();
    _subscription = null;
    await _transport.disconnect();
  }

  Future<void> _runLoop(int generation) async {
    var attempt = 0;
    while (_running && generation == _generation) {
      try {
        final stream = await _transport.connect();
        if (!_running || generation != _generation) {
          await _transport.disconnect();
          return;
        }

        attempt = 0;
        unawaited(_requestPull(generation));

        final done = Completer<void>();
        _connectionDone = done;
        _subscription = stream.listen(
          (_) => unawaited(_requestPull(generation)),
          onError: (_) {
            if (!done.isCompleted) done.complete();
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );
        await done.future;
        if (!_running || generation != _generation) return;
        _connectionDone = null;
        await _subscription?.cancel();
        _subscription = null;
        await _transport.disconnect();
      } on Object {
        // A failed connection is retried below.
      }

      if (!_running || generation != _generation) return;
      await _delay(_backoffFor(attempt++));
    }
  }

  Duration _backoffFor(int attempt) {
    final shift = math.min(attempt, 10);
    final milliseconds = baseDelay.inMilliseconds * (1 << shift);
    return Duration(
      milliseconds: math.min(milliseconds, maxDelay.inMilliseconds),
    );
  }

  Future<void> _requestPull(int generation) async {
    if (_isPulling) {
      _pendingPull = true;
      return;
    }

    _isPulling = true;
    try {
      do {
        _pendingPull = false;
        if (!_running || generation != _generation) return;
        try {
          await _onSyncNeeded();
        } on Object {
          // Sync failures do not terminate the realtime listener.
        }
      } while (_pendingPull && _running && generation == _generation);
    } finally {
      _isPulling = false;
      final shouldPullForCurrentGeneration = _pendingPull && _running;
      final currentGeneration = _generation;
      _pendingPull = false;
      if (shouldPullForCurrentGeneration) {
        unawaited(_requestPull(currentGeneration));
      }
    }
  }
}
