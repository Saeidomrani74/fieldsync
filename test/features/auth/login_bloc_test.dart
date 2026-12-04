import 'package:bloc_test/bloc_test.dart';
import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/auth/domain/auth_repository.dart';
import 'package:fieldsync/features/auth/presentation/bloc/login_bloc.dart';
import 'package:fieldsync/features/auth/presentation/bloc/login_event.dart';
import 'package:fieldsync/features/auth/presentation/bloc/login_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AuthState authState;

  setUp(() {
    authState = AuthState();
  });

  tearDown(() {
    authState.dispose();
  });

  blocTest<LoginBloc, LoginState>(
    'marks the user authenticated after successful login',
    build: () => LoginBloc(
      repository: _FakeAuthRepository(const Ok(null)),
      authState: authState,
    ),
    act: (bloc) => bloc.add(
      const LoginSubmitted(email: 'user@example.test', password: 'secret'),
    ),
    expect: () => const [LoginSubmitting(), LoginInitial()],
    verify: (_) => expect(authState.isAuthenticated, isTrue),
  );

  blocTest<LoginBloc, LoginState>(
    'emits the repository failure without authenticating',
    build: () => LoginBloc(
      repository: _FakeAuthRepository(const Err(ValidationFailure())),
      authState: authState,
    ),
    act: (bloc) => bloc.add(
      const LoginSubmitted(email: 'user@example.test', password: 'bad'),
    ),
    expect: () => const [LoginSubmitting(), LoginFailed(ValidationFailure())],
    verify: (_) => expect(authState.isAuthenticated, isFalse),
  );
}

class _FakeAuthRepository implements AuthRepository {
  const _FakeAuthRepository(this.result);

  final Result<void, Failure> result;

  @override
  Future<Result<void, Failure>> login({
    required String email,
    required String password,
  }) async => result;
}
