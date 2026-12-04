import 'dart:async';
import 'dart:collection';

import 'package:fieldsync/features/sync/data/realtime_sync_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pulls on connect and on each realtime hint', () async {
    final transport = FakeRealtimeTransport();
    final firstPull = Completer<void>();
    final secondPull = Completer<void>();
    var pullCount = 0;
    final client = RealtimeSyncClient(
      transport: transport,
      onSyncNeeded: () async {
        pullCount++;
        if (pullCount == 1) firstPull.complete();
        if (pullCount == 2) secondPull.complete();
      },
    );
    addTearDown(client.stop);

    client.start();
    final stream = await transport.nextStream();
    await firstPull.future;
    stream.add(const RealtimeHint(latestSeq: 12));
    await secondPull.future;

    expect(pullCount, 2);
  });

  test('coalesces hints arriving during a pull into one trailing pull', () async {
    final transport = FakeRealtimeTransport();
    final firstPullStarted = Completer<void>();
    final finishFirstPull = Completer<void>();
    final secondPullStarted = Completer<void>();
    var pullCount = 0;
    var activePulls = 0;
    var maxActivePulls = 0;
    final client = RealtimeSyncClient(
      transport: transport,
      onSyncNeeded: () async {
        pullCount++;
        activePulls++;
        if (activePulls > maxActivePulls) maxActivePulls = activePulls;
        try {
          if (pullCount == 1) {
            firstPullStarted.complete();
            await finishFirstPull.future;
          } else if (pullCount == 2) {
            secondPullStarted.complete();
          }
        } finally {
          activePulls--;
        }
      },
    );
    addTearDown(client.stop);

    client.start();
    final stream = await transport.nextStream();
    await firstPullStarted.future;
    stream
      ..add(const RealtimeHint(latestSeq: 1))
      ..add(const RealtimeHint(latestSeq: 2))
      ..add(const RealtimeHint(latestSeq: 3));
    expect(pullCount, 1);

    finishFirstPull.complete();
    await secondPullStarted.future;
    expect(pullCount, 2);
    expect(maxActivePulls, 1);
  });

  test('backs off exponentially, caps delay, and resets after reconnect', () async {
    final transport = FakeRealtimeTransport();
    final delays = ControlledDelays();
    final reconnected = Completer<void>();
    transport.enqueueFailure();
    transport.enqueueFailure();
    transport.enqueueFailure();
    transport.enqueueFailure();
    transport.enqueueFailure();
    transport.enqueueFailure();
    transport.enqueueFailure();
    final reconnectStream = transport.createStream();
    transport.enqueueStream(reconnectStream);
    transport.enqueueFailure();

    final client = RealtimeSyncClient(
      transport: transport,
      onSyncNeeded: () async {
        if (!reconnected.isCompleted) reconnected.complete();
      },
      delay: delays.call,
    );
    addTearDown(client.stop);
    client.start();

    final expectedDelays = [
      const Duration(seconds: 1),
      const Duration(seconds: 2),
      const Duration(seconds: 4),
      const Duration(seconds: 8),
      const Duration(seconds: 16),
      const Duration(seconds: 30),
      const Duration(seconds: 30),
    ];
    for (var index = 0; index < expectedDelays.length; index++) {
      expect(await delays.nextDelay(), expectedDelays[index]);
      delays.release(index);
    }

    await reconnected.future;
    await reconnectStream.close();
    expect(await delays.nextDelay(), const Duration(seconds: 1));
    delays.release(expectedDelays.length);
    expect(await delays.nextDelay(), const Duration(seconds: 2));
  });

  test('stop cancels reconnects and prevents queued pulls', () async {
    final transport = FakeRealtimeTransport();
    final delays = ControlledDelays();
    final finishPull = Completer<void>();
    final pullStarted = Completer<void>();
    var pullCount = 0;
    final client = RealtimeSyncClient(
      transport: transport,
      onSyncNeeded: () async {
        pullCount++;
        if (pullCount == 1) {
          pullStarted.complete();
          await finishPull.future;
        }
      },
      delay: delays.call,
    );
    client.start();
    final stream = await transport.nextStream();
    await pullStarted.future;
    stream.add(const RealtimeHint());

    await client.stop();
    finishPull.complete();
    await Future<void>.delayed(Duration.zero);

    expect(pullCount, 1);
    expect(transport.disconnectCount, 1);
    expect(transport.connectCount, 1);
  });

  test('stop during backoff prevents another connection attempt', () async {
    final transport = FakeRealtimeTransport()..enqueueFailure();
    final delays = ControlledDelays();
    final client = RealtimeSyncClient(
      transport: transport,
      onSyncNeeded: () async {},
      delay: delays.call,
    );
    client.start();

    expect(await delays.nextDelay(), const Duration(seconds: 1));
    await client.stop();
    delays.release(0);
    await Future<void>.delayed(Duration.zero);

    expect(transport.connectCount, 1);
    expect(transport.disconnectCount, 1);
  });
}

final class FakeRealtimeTransport implements RealtimeTransport {
  final Queue<Future<StreamController<RealtimeHint>> Function()> _outcomes =
      Queue();
  final List<StreamController<RealtimeHint>> _streams = [];
  final List<StreamController<RealtimeHint>> _connectedStreams = [];
  final List<Completer<void>> _streamSignals = [];
  int _nextStreamIndex = 0;
  int connectCount = 0;
  int disconnectCount = 0;

  void enqueueFailure() {
    _outcomes.add(
      () => Future<StreamController<RealtimeHint>>.error(
        StateError('offline'),
      ),
    );
  }

  void enqueueStream(StreamController<RealtimeHint> stream) {
    _outcomes.add(() => Future.value(stream));
  }

  StreamController<RealtimeHint> createStream() {
    final stream = StreamController<RealtimeHint>(sync: true);
    _streams.add(stream);
    return stream;
  }

  Future<StreamController<RealtimeHint>> nextStream() async {
    final index = _nextStreamIndex++;
    while (_connectedStreams.length <= index) {
      final signal = Completer<void>();
      _streamSignals.add(signal);
      await signal.future;
    }
    return _connectedStreams[index];
  }

  @override
  Future<Stream<RealtimeHint>> connect() async {
    connectCount++;
    final stream = await (_outcomes.isNotEmpty
        ? _outcomes.removeFirst()()
        : Future.value(createStream()));
    _connectedStreams.add(stream);
    if (_streamSignals.isNotEmpty) _streamSignals.removeAt(0).complete();
    return stream.stream;
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
    for (final stream in _streams) {
      if (!stream.isClosed) await stream.close();
    }
  }
}

final class ControlledDelays {
  final List<Duration> durations = [];
  final List<Completer<void>> _releases = [];
  final List<Completer<void>> _signals = [];
  int _nextIndex = 0;

  Future<void> call(Duration duration) {
    durations.add(duration);
    final release = Completer<void>();
    _releases.add(release);
    if (_signals.isNotEmpty) {
      _signals.removeAt(0).complete();
    }
    return release.future;
  }

  Future<Duration> nextDelay() async {
    final index = _nextIndex++;
    while (durations.length <= index) {
      final signal = Completer<void>();
      _signals.add(signal);
      await signal.future;
    }
    return durations[index];
  }

  void release(int index) => _releases[index].complete();
}
