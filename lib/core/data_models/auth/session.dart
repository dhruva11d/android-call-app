import 'package:equatable/equatable.dart';

import 'user.dart';

class Session extends Equatable {
  const Session({
    required this.accessToken,
    required this.accessExpiresAt,
    required this.refreshToken,
    required this.user,
  });

  factory Session.fromJson(Map<String, dynamic> j) => Session(
        accessToken: j['access_token'] as String,
        accessExpiresAt: DateTime.parse(j['access_expires_at'] as String),
        refreshToken: j['refresh_token'] as String,
        user: User.fromJson(j['user'] as Map<String, dynamic>),
      );

  final String accessToken;
  final DateTime accessExpiresAt;
  final String refreshToken;
  final User user;

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'access_expires_at': accessExpiresAt.toUtc().toIso8601String(),
        'refresh_token': refreshToken,
        'user': user.toJson(),
      };

  // A session holds two secrets, so it never prints them.
  @override
  String toString() => 'Session(${user.id})';

  @override
  List<Object?> get props => [accessToken, accessExpiresAt, refreshToken, user];
}
