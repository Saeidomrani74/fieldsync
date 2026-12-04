import 'package:equatable/equatable.dart';

sealed class Failure extends Equatable {
  const Failure();
}

final class NetworkFailure extends Failure {
  const NetworkFailure();

  @override
  List<Object?> get props => [];
}

final class ServerFailure extends Failure {
  const ServerFailure(this.code);
  final int code;

  @override
  List<Object?> get props => [code];
}

final class UnauthorizedFailure extends Failure {
  const UnauthorizedFailure();

  @override
  List<Object?> get props => [];
}

final class NotFoundFailure extends Failure {
  const NotFoundFailure();

  @override
  List<Object?> get props => [];
}

final class ValidationFailure extends Failure {
  const ValidationFailure();

  @override
  List<Object?> get props => [];
}

final class CancelledFailure extends Failure {
  const CancelledFailure();

  @override
  List<Object?> get props => [];
}

final class UnknownFailure extends Failure {
  const UnknownFailure();

  @override
  List<Object?> get props => [];
}

String failureMessage(Failure failure) => switch (failure) {
  NetworkFailure() => 'No internet',
  ServerFailure(:final code) => 'Server error $code',
  UnauthorizedFailure() => 'Please log in again',
  NotFoundFailure() => 'The requested service was not found',
  ValidationFailure() => 'Please check your email and password',
  CancelledFailure() => 'Request cancelled',
  UnknownFailure() => 'Something went wrong',
};
