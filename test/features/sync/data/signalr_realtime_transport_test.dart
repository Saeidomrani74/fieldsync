import 'package:fieldsync/features/sync/data/signalr_realtime_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseSyncHint', () {
    test('parses latestSeq', () {
      final hint = parseSyncHint([
        {'latestSeq': 42},
      ]);
      expect(hint.latestSeq, 42);
    });

    test('returns an empty hint for null or empty args', () {
      expect(parseSyncHint(null).latestSeq, isNull);
      expect(parseSyncHint([]).latestSeq, isNull);
    });

    test('returns an empty hint for non-numeric latestSeq', () {
      expect(
        parseSyncHint([
          {'latestSeq': '42'},
        ]).latestSeq,
        isNull,
      );
    });
  });
}
