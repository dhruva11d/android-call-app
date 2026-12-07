import 'package:equatable/equatable.dart';

class User extends Equatable {
  const User({required this.id, required this.username, required this.displayName});

  factory User.fromJson(Map<String, dynamic> j) => User(
        id: j['id'] as String,
        username: j['username'] as String? ?? '',
        displayName: j['display_name'] as String,
      );

  final String id;
  final String username;
  final String displayName;

  Map<String, dynamic> toJson() => {'id': id, 'username': username, 'display_name': displayName};

  @override
  List<Object?> get props => [id, username, displayName];
}
