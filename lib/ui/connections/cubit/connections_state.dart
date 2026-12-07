part of 'connections_cubit.dart';

class ConnectionsState extends Equatable {
  const ConnectionsState({
    this.loading = false,
    this.people = const [],
    this.inviteCode,
    this.errorCode,
    this.connected,
  });

  final bool loading;
  final List<Connection> people;

  /// Shown once: the server keeps only a hash, so it cannot be fetched again.
  final String? inviteCode;

  final String? errorCode;

  /// The result of the code just redeemed.
  final RedeemResult? connected;

  ConnectionsState copyWith({
    bool? loading,
    List<Connection>? people,
    String? inviteCode,
    String? errorCode,
    RedeemResult? connected,
  }) =>
      ConnectionsState(
        loading: loading ?? this.loading,
        people: people ?? this.people,
        inviteCode: inviteCode ?? this.inviteCode,
        // These two belong to the action that produced them, so they are never carried over.
        errorCode: errorCode,
        connected: connected,
      );

  @override
  List<Object?> get props => [loading, people, inviteCode, errorCode, connected];
}
