import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/di/service_locator.dart';
import '../../../../core/managers/device/device_platform.dart';
import '../../../../localization/language/languages.dart';

/// Shown when Android will not open a call full screen on this phone. Calls still ring as a banner.
class FullScreenBanner extends StatefulWidget {
  const FullScreenBanner({super.key});

  @override
  State<FullScreenBanner> createState() => _FullScreenBannerState();
}

class _FullScreenBannerState extends State<FullScreenBanner> with WidgetsBindingObserver {
  bool _blocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The person comes back from the settings page: look again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    final allowed = await serviceLocator<DevicePlatform>().canShowFullScreen();
    if (mounted && _blocked == allowed) setState(() => _blocked = !allowed);
  }

  @override
  Widget build(BuildContext context) {
    if (!_blocked) return const SizedBox.shrink();
    final languages = Languages.of(context);
    return MaterialBanner(
      content: Text(languages.fullScreenBlocked),
      actions: [
        TextButton(
          onPressed: () => serviceLocator<DevicePlatform>().openFullScreenSettings(),
          child: Text(languages.allow),
        ),
      ],
    );
  }
}
