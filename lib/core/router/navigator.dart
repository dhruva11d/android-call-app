import 'package:flutter/material.dart';

import '../../ui/auth/ui/pages/login_screen.dart';
import '../../ui/auth/ui/pages/register_screen.dart';
import '../../ui/call/ui/pages/call_screen.dart';
import '../../ui/call/ui/pages/group_screen.dart';
import '../../ui/connections/ui/pages/home_screen.dart';

class Routes {
  static const String login = '/login';
  static const String register = '/register';
  static const String home = '/home';
  static const String call = '/call';
  static const String group = '/group';

  /// For navigation that comes from the server (a call, a forced sign-out) and not from a screen.
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    final Widget page = switch (settings.name) {
      register => const RegisterScreen(),
      home => const HomeScreen(),
      call => const CallScreen(),
      group => const GroupScreen(),
      _ => const LoginScreen(),
    };
    return MaterialPageRoute<void>(builder: (_) => page, settings: settings);
  }
}
