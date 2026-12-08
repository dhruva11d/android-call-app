import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../../../config/environment/environment.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../localization/language/languages.dart';

/// In development builds, says which server this build talks to: "cannot reach the server" is most
/// often an app built with another address.
class ServerHint extends StatelessWidget {
  const ServerHint({super.key});

  @override
  Widget build(BuildContext context) {
    final environment = serviceLocator<Environment>();
    if (!environment.isDev) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: 16.h),
      child: Text(
        Languages.of(context).serverAddress(environment.serverUrl),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
