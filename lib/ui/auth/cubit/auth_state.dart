part of 'auth_cubit.dart';

sealed class AuthState extends Equatable {
  const AuthState();

  @override
  List<Object?> get props => [];
}

/// The app has just started and is looking for a saved login.
class AuthUnknown extends AuthState {
  const AuthUnknown();
}

class AuthSignedOut extends AuthState {
  const AuthSignedOut({this.errorCode});

  final String? errorCode;

  @override
  List<Object?> get props => [errorCode];
}

class AuthBusy extends AuthState {
  const AuthBusy();
}

class AuthSignedIn extends AuthState {
  const AuthSignedIn(this.user);

  final User user;

  @override
  List<Object?> get props => [user];
}
