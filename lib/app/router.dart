import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'auth_state.dart';

GoRouter createAppRouter({
  required AuthStateListenable authState,
  required Widget home,
}) {
  return GoRouter(
    refreshListenable: authState,
    redirect: (context, state) {
      final path = state.uri.path;
      if (path.startsWith('/tasks/') && !authState.isAuthenticated) {
        return Uri(
          path: '/login',
          queryParameters: {'from': state.uri.toString()},
        ).toString();
      }

      if (path == '/login' && authState.isAuthenticated) {
        return _safeReturnTarget(state.uri.queryParameters['from']);
      }

      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => home),
      GoRoute(
        path: '/login',
        builder: (context, state) => _LoginPage(authState: authState),
      ),
      GoRoute(
        path: '/tasks/:taskId',
        builder: (context, state) =>
            _TaskPage(taskId: state.pathParameters['taskId']!),
      ),
    ],
  );
}

String _safeReturnTarget(String? from) {
  if (from == null || !from.startsWith('/') || from.startsWith('//')) {
    return '/';
  }

  final uri = Uri.tryParse(from);
  if (uri == null ||
      uri.hasAuthority ||
      uri.hasScheme ||
      uri.path == '/login' ||
      uri.path.startsWith('//')) {
    return '/';
  }
  return from;
}

class _LoginPage extends StatelessWidget {
  const _LoginPage({required this.authState});

  final AuthStateListenable authState;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Login')),
      body: Center(
        child: ElevatedButton(
          onPressed: authState.markAuthenticated,
          child: const Text('Sign in'),
        ),
      ),
    );
  }
}

class _TaskPage extends StatelessWidget {
  const _TaskPage({required this.taskId});

  final String taskId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Task')),
      body: Center(child: Text('Task $taskId')),
    );
  }
}
