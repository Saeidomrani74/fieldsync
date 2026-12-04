import 'package:fieldsync/core/error/failure.dart';
import 'package:fieldsync/core/result/result.dart';

abstract interface class AuthRepository {
  Future<Result<void, Failure>> login({
    required String email,
    required String password,
  });
}
