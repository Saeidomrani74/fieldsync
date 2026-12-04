import 'package:flutter/foundation.dart';

abstract interface class AuthStateListenable implements Listenable {
  bool get isAuthenticated;
  void markAuthenticated();
  void markUnauthenticated();
}

class AuthState extends ChangeNotifier implements AuthStateListenable {
  bool _isAuthenticated = false;

  @override
  bool get isAuthenticated => _isAuthenticated;

  @override
  void markAuthenticated() {
    _updateAuthentication(true);
  }

  @override
  void markUnauthenticated() {
    _updateAuthentication(false);
  }

  void _updateAuthentication(bool value) {
    if (_isAuthenticated == value) return;
    _isAuthenticated = value;
    notifyListeners();
  }
}
