import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/features/auth/domain/auth_repository.dart';
import 'package:fieldsync/features/auth/presentation/bloc/login_event.dart';
import 'package:fieldsync/features/auth/presentation/bloc/login_state.dart';

class LoginBloc extends Bloc<LoginEvent, LoginState> {
  LoginBloc({required this._repository, required this._authState})
    : super(const LoginInitial()) {
    on<LoginSubmitted>((event, emit) async {
      emit(const LoginSubmitting());
      final result = await _repository.login(
        email: event.email,
        password: event.password,
      );
      switch (result) {
        case Ok():
          _authState.markAuthenticated();
          emit(const LoginInitial());
        case Err(:final error):
          emit(LoginFailed(error));
      }
    }, transformer: droppable());
  }

  final AuthRepository _repository;
  final AuthStateListenable _authState;
}
