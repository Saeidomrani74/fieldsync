import 'dart:async';

import 'package:signalr_hub/signalr_client.dart';

import 'realtime_sync_client.dart';

const _syncHintMethod = 'SyncHint';

RealtimeHint parseSyncHint(List<Object?>? args) {
  final first = (args != null && args.isNotEmpty) ? args.first : null;
  if (first is Map) {
    final rawSeq = first['latestSeq'];
    if (rawSeq is num) {
      return RealtimeHint(latestSeq: rawSeq.toInt());
    }
  }
  return const RealtimeHint();
}

final class SignalRRealtimeTransport implements RealtimeTransport {
  SignalRRealtimeTransport({
    required this.hubUrl,
    required this.readAccessToken,
  });

  final String hubUrl;
  final Future<String?> Function() readAccessToken;

  HubConnection? _connection;
  StreamController<RealtimeHint>? _controller;

  @override
  Future<Stream<RealtimeHint>> connect() async {
    await disconnect();
    final controller = StreamController<RealtimeHint>();
    final connection = HubConnectionBuilder()
        .withUrl(
          hubUrl,
          options: HttpConnectionOptions(
            accessTokenFactory: () async => await readAccessToken() ?? '',
          ),
        )
        .build();

    connection.on(_syncHintMethod, (args) {
      if (!controller.isClosed) controller.add(parseSyncHint(args));
    });
    connection.onclose(({error}) {
      if (controller.isClosed) return;
      if (error != null) controller.addError(error);
      unawaited(controller.close());
    });

    _connection = connection;
    _controller = controller;
    try {
      await connection.start();
    } on Object {
      await disconnect();
      rethrow;
    }
    return controller.stream;
  }

  @override
  Future<void> disconnect() async {
    final connection = _connection;
    final controller = _controller;
    _connection = null;
    _controller = null;
    await connection?.stop();
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }
  }
}
