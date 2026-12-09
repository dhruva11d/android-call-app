import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'background_push.dart';

/// What the app needs from Firebase, so that the rest of the app and its tests do not depend on it.
abstract class PushGateway {
  /// At app start: connects to Firebase and says who handles a push that arrives while the app is closed.
  Future<void> init();

  /// This phone's push address, or null if Firebase has none yet.
  Future<String?> token();

  /// A new address, when Firebase replaces the old one.
  Stream<String> get tokenChanges;

  /// Asks for the notification permission. Calls still ring with the app open when it is refused.
  Future<bool> askPermission();
}

class FirebasePushGateway implements PushGateway {
  @override
  Future<void> init() async {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(onBackgroundPush);
  }

  @override
  Future<String?> token() => FirebaseMessaging.instance.getToken();

  @override
  Stream<String> get tokenChanges => FirebaseMessaging.instance.onTokenRefresh;

  @override
  Future<bool> askPermission() async {
    final settings = await FirebaseMessaging.instance.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized;
  }
}
