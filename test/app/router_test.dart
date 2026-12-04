import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/app/router.dart';
import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';
import 'package:fieldsync/features/auth/domain/auth_repository.dart';
import 'package:fieldsync/features/auth/presentation/bloc/login_bloc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('login redirects to a protected deep link after success', (
    tester,
  ) async {
    final authState = _FakeAuthState();
    final router = createAppRouter(
      authState: authState,
      createLoginBloc: () => LoginBloc(
        repository: const _FakeAuthRepository(),
        authState: authState,
      ),
      home: const Scaffold(body: Text('Home')),
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.go('/tasks/42');
    await tester.pumpAndSettle();

    expect(find.text('Login'), findsOneWidget);
    expect(
      router.routeInformationProvider.value.uri.queryParameters['from'],
      '/tasks/42',
    );

    await _submitLogin(tester);
    await tester.pumpAndSettle();

    expect(find.text('Task 42'), findsOneWidget);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/tasks/42');
  });

  testWidgets('rejects an external login return target', (tester) async {
    final authState = _FakeAuthState();
    final router = createAppRouter(
      authState: authState,
      createLoginBloc: () => LoginBloc(
        repository: const _FakeAuthRepository(),
        authState: authState,
      ),
      home: const Scaffold(body: Text('Home')),
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.go('/login?from=%2F%2Fexample.com');
    await tester.pumpAndSettle();

    expect(find.text('Login'), findsOneWidget);
    authState.markAuthenticated();
    await tester.pumpAndSettle();

    expect(find.text('Home'), findsOneWidget);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/');
  });

  testWidgets('keeps login open and shows the mapped failure', (tester) async {
    final authState = _FakeAuthState();
    final router = createAppRouter(
      authState: authState,
      createLoginBloc: () => LoginBloc(
        repository: const _FakeAuthRepository(Err(ValidationFailure())),
        authState: authState,
      ),
      home: const Scaffold(body: Text('Home')),
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.go('/login?from=%2Ftasks%2F42');
    await tester.pumpAndSettle();
    await _submitLogin(tester);
    await tester.pumpAndSettle();

    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Please check your email and password'), findsOneWidget);
    expect(authState.isAuthenticated, isFalse);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/login');
  });

  testWidgets('redirects to login when the session expires on a task', (
    tester,
  ) async {
    final authState = AuthState()..markAuthenticated();
    final router = createAppRouter(
      authState: authState,
      createLoginBloc: () => LoginBloc(
        repository: const _FakeAuthRepository(),
        authState: authState,
      ),
      home: const Scaffold(body: Text('Home')),
    );
    addTearDown(router.dispose);
    addTearDown(authState.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.go('/tasks/42');
    await tester.pumpAndSettle();
    expect(find.text('Task 42'), findsOneWidget);

    authState.markUnauthenticated();
    await tester.pumpAndSettle();

    expect(find.text('Login'), findsOneWidget);
    expect(
      router.routeInformationProvider.value.uri.queryParameters['from'],
      '/tasks/42',
    );
  });
}

class _FakeAuthState extends ChangeNotifier implements AuthStateListenable {
  bool _isAuthenticated = false;

  @override
  bool get isAuthenticated => _isAuthenticated;

  @override
  void markAuthenticated() {
    if (_isAuthenticated) return;
    _isAuthenticated = true;
    notifyListeners();
  }

  @override
  void markUnauthenticated() {
    if (!_isAuthenticated) return;
    _isAuthenticated = false;
    notifyListeners();
  }
}

class _FakeAuthRepository implements AuthRepository {
  const _FakeAuthRepository([this.result = const Ok<void, Failure>(null)]);

  final Result<void, Failure> result;

  @override
  Future<Result<void, Failure>> login({
    required String email,
    required String password,
  }) async => result;
}

Future<void> _submitLogin(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('login-email')), 'user@test.com');
  await tester.enterText(find.byKey(const Key('login-password')), 'secret');
  await tester.tap(find.text('Sign in'));
}
