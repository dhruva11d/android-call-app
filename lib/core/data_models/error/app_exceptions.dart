/// The server answered with an error: PROTOCOL.md section 2, `{"error": code, "message": text}`.
class ApiException implements Exception {
  const ApiException(this.status, this.code, [this.message = '']);

  final int status;
  final String code;
  final String message;

  bool get isUnauthorized => status == 401 && code == 'unauthorized';

  @override
  String toString() => 'ApiException($status $code)';
}

/// The server could not be reached or did not answer in time. Never a reason to sign anyone out.
class NetworkException implements Exception {
  const NetworkException([this.cause]);

  final Object? cause;

  @override
  String toString() => 'NetworkException';
}

/// The login is over for good: the app goes to sign-in.
class SignedOutException implements Exception {
  const SignedOutException();
}

/// The server refused a request made on the events socket.
class EventError implements Exception {
  const EventError(this.code);

  final String code;

  @override
  String toString() => 'EventError($code)';
}

/// There is no live socket, or it dropped before the answer came.
class NotOnlineException implements Exception {
  const NotOnlineException();
}

/// The code the UI turns into text (see `Languages.errorMessage`).
String errorCodeOf(Object error) => switch (error) {
      ApiException e => e.code,
      EventError e => e.code,
      NetworkException _ || NotOnlineException _ => 'offline',
      _ => 'unknown',
    };
