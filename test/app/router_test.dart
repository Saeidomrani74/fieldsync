import 'package:fieldsync/app/auth_state.dart';
import 'package:fieldsync/app/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('preserves a protected deep link through login', (tester) async {
    final authState = _FakeAuthState();
    final router = createAppRouter(
      authState: authState,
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

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Task 42'), findsOneWidget);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/tasks/42');
  });

  testWidgets('rejects an external login return target', (tester) async {
    final authState = _FakeAuthState();
    final router = createAppRouter(
      authState: authState,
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

  testWidgets('redirects to login when the session expires on a task', (
    tester,
  ) async {
    final authState = AuthState()..markAuthenticated();
    final router = createAppRouter(
      authState: authState,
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
}
