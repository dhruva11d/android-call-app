import 'package:equatable/equatable.dart';

class Connection extends Equatable {
  const Connection({required this.id, required this.displayName});

  factory Connection.fromJson(Map<String, dynamic> j) =>
      Connection(id: j['id'] as String, displayName: j['display_name'] as String);

  final String id;
  final String displayName;

  @override
  List<Object?> get props => [id, displayName];
}

class RedeemResult extends Equatable {
  const RedeemResult({required this.person, required this.alreadyConnected});

  final Connection person;
  final bool alreadyConnected;

  @override
  List<Object?> get props => [person, alreadyConnected];
}
