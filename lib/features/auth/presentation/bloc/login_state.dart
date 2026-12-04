import 'package:equatable/equatable.dart';
import 'package:fieldsync/core/error/failure.dart';

sealed class LoginState extends Equatable {
  const LoginState();
}

final class LoginInitial extends LoginState {
  const LoginInitial();

  @override
  List<Object?> get props => [];
}

final class LoginSubmitting extends LoginState {
  const LoginSubmitting();

  @override
  List<Object?> get props => [];
}

final class LoginFailed extends LoginState {
  const LoginFailed(this.failure);

  final Failure failure;

  @override
  List<Object?> get props => [failure];
}
