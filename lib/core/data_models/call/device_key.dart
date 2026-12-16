import 'package:equatable/equatable.dart';

/// The public half of one device's encryption keys, as the server keeps it (standard base64).
class DeviceKey extends Equatable {
  const DeviceKey({required this.deviceId, required this.ecdhPublic, required this.signPublic});

  factory DeviceKey.fromJson(Map<String, dynamic> j) => DeviceKey(
        deviceId: j['device_id'] as String,
        ecdhPublic: j['ecdh_public'] as String,
        signPublic: j['sign_public'] as String,
      );

  final String deviceId;
  final String ecdhPublic;
  final String signPublic;

  Map<String, Object?> toJson() => {'device_id': deviceId, 'ecdh_public': ecdhPublic, 'sign_public': signPublic};

  @override
  List<Object?> get props => [deviceId, ecdhPublic, signPublic];
}
