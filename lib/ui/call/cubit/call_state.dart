part of 'call_cubit.dart';

sealed class CallState extends Equatable {
  const CallState();
}

class CallIdle extends CallState {
  const CallIdle({this.errorCode});

  /// Why the last attempt did not become a call.
  final String? errorCode;

  @override
  List<Object?> get props => [errorCode];
}

/// `call.start` was sent and the server has not answered yet.
class CallStarting extends CallState {
  const CallStarting(this.peer);

  final Connection peer;

  @override
  List<Object?> get props => [peer];
}

class CallOngoing extends CallState {
  const CallOngoing(this.call, {this.errorCode});

  final CallData call;

  /// A problem with the last tap, for example no connection. The call itself is unchanged.
  final String? errorCode;

  @override
  List<Object?> get props => [call, errorCode];
}

class CallOver extends CallState {
  const CallOver(this.call, this.reason);

  final CallData call;

  /// The server's `end_reason`, or null if it could not be learned.
  final String? reason;

  @override
  List<Object?> get props => [call, reason];
}
