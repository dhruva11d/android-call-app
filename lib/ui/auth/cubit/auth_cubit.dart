import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../core/data_models/auth/session.dart';
import '../../../core/data_models/auth/user.dart';
import '../../../core/data_models/error/app_exceptions.dart';
import '../../../core/repository/repository.dart';

part 'auth_state.dart';

class AuthCubit extends Cubit<AuthState> {
  AuthCubit(this.repository) : super(const AuthUnknown()) {
    _subscription = repository.sessionChanges.listen(_onSession);
  }

  final AppRepository repository;
  late final StreamSubscription<Session?> _subscription;
  bool _leaving = false;

  Future<void> start() async {
    final session = await repository.restoreSession();
    emit(session == null ? const AuthSignedOut() : AuthSignedIn(session.user));
  }

  Future<void> register({required String username, required String displayName, required String password}) =>
      _enter(() => repository.register(username, displayName, password));

  Future<void> login({required String username, required String password}) =>
      _enter(() => repository.login(username, password));

  Future<void> logout() async {
    _leaving = true;
    await repository.logout();
    _leaving = false;
    emit(const AuthSignedOut());
  }

  Future<void> _enter(Future<Session> Function() signIn) async {
    if (state is AuthBusy) return;
    emit(const AuthBusy());
    try {
      emit(AuthSignedIn((await signIn()).user));
    } on ApiException catch (e) {
      emit(AuthSignedOut(errorCode: errorCodeOf(e)));
    } on NetworkException catch (e) {
      emit(AuthSignedOut(errorCode: errorCodeOf(e)));
    }
  }

  // The server ended the login while the app was in use (password changed, signed out elsewhere).
  void _onSession(Session? session) {
    if (session == null && state is AuthSignedIn && !_leaving) {
      emit(const AuthSignedOut(errorCode: 'signed_out'));
    }
  }

  @override
  Future<void> close() async {
    await _subscription.cancel();
    return super.close();
  }
}
