import 'package:equatable/equatable.dart';

final class OutboxSummary extends Equatable {
  const OutboxSummary({required this.pendingCount, required this.poisonCount});

  final int pendingCount;
  final int poisonCount;

  @override
  List<Object?> get props => [pendingCount, poisonCount];
}
