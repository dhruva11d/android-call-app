import 'package:flutter/services.dart';

/// What the app needs from Android itself (MainActivity.kt).
abstract class DevicePlatform {
  /// The phone's ringtone and vibration, as the ringer setting allows.
  Future<void> startRinging();

  Future<void> stopRinging();

  /// Whether the app may be seen over the lock screen. True only while there is a call: nobody may read
  /// the contacts of a locked phone.
  Future<void> setCallOnLockScreen(bool allowed);

  /// Keeps the camera and microphone usable off screen. False if Android would not start it yet.
  Future<bool> startCallService({required String title, required String text});

  Future<void> stopCallService();

  /// False when the person has switched off full-screen call notifications for this app.
  Future<bool> canShowFullScreen();

  Future<void> openFullScreenSettings();
}

class AndroidDevicePlatform implements DevicePlatform {
  static const _channel = MethodChannel('com.callapp.call_app/device');

  @override
  Future<void> startRinging() => _channel.invokeMethod('startRinging');

  @override
  Future<void> stopRinging() => _channel.invokeMethod('stopRinging');

  @override
  Future<void> setCallOnLockScreen(bool allowed) => _channel.invokeMethod('setCallOnLockScreen', allowed);

  @override
  Future<bool> startCallService({required String title, required String text}) async =>
      await _channel.invokeMethod<bool>('startCallService', {'title': title, 'text': text}) ?? false;

  @override
  Future<void> stopCallService() => _channel.invokeMethod('stopCallService');

  @override
  Future<bool> canShowFullScreen() async => await _channel.invokeMethod<bool>('canShowFullScreen') ?? true;

  @override
  Future<void> openFullScreenSettings() => _channel.invokeMethod('openFullScreenSettings');
}
