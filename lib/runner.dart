import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import 'config/environment/environment.dart';
import 'core/const/constants.dart';
import 'core/data_models/call/call_data.dart';
import 'core/events/events_client.dart';
import 'core/di/service_locator.dart';
import 'core/logger/logger.dart';
import 'core/managers/e2ee/key_manager.dart';
import 'core/managers/media/audio_setup.dart';
import 'core/managers/push/push_gateway.dart';
import 'core/managers/push/push_manager.dart';
import 'core/router/navigator.dart';
import 'localization/localizations_delegate.dart';
import 'ui/auth/cubit/auth_cubit.dart';
import 'ui/call/cubit/call_cubit.dart';
import 'ui/call/cubit/group_cubit.dart';
import 'ui/call/cubit/media_cubit.dart';
import 'ui/call/ui/widgets/call_device_watcher.dart';
import 'ui/connections/cubit/connections_cubit.dart';
import 'ui/connections/cubit/link_cubit.dart';
import 'ui/splash/splash_screen.dart';
import 'ui/theme/theme_const.dart';

/// App launch.
Future<void> run(Environment env) async {
  await runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      if (env.serverUrl.isEmpty) throw StateError('build with --dart-define=CALL_SERVER=http://ADDRESS:8099');
      await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      await setUpAudio();
      setUpServiceLocator(env);
      Logger.log(tag: LogTag.app, message: 'server ${env.serverUrl}');
      await _startPush();
      runApp(const CallApp());
    },
    reportCrash,
  );
}

/// Without Firebase settings the app still runs and rings while it is open.
Future<void> _startPush() async {
  try {
    await serviceLocator<PushGateway>().init();
  } catch (e) {
    Logger.log(tag: LogTag.app, message: 'push is off: $e');
  }
}

void reportCrash(Object exception, StackTrace stack) =>
    Logger.log(tag: LogTag.crash, message: '$exception\n$stack');

class CallApp extends StatelessWidget {
  const CallApp({super.key});

  @override
  Widget build(BuildContext context) => MultiBlocProvider(
        providers: [
          BlocProvider(create: (_) => serviceLocator<AuthCubit>()),
          BlocProvider(create: (_) => serviceLocator<ConnectionsCubit>()),
          // Not lazy: they must be listening before the server says anything.
          BlocProvider(create: (_) => serviceLocator<LinkCubit>(), lazy: false),
          BlocProvider(create: (_) => serviceLocator<CallCubit>(), lazy: false),
          BlocProvider(create: (_) => serviceLocator<GroupCubit>(), lazy: false),
          BlocProvider(create: (_) => serviceLocator<MediaCubit>()),
          BlocProvider(create: (_) => serviceLocator<KeyManager>(), lazy: false),
        ],
        child: ScreenUtilInit(
          designSize: Constants.designSize,
          minTextAdapt: true,
          builder: (context, _) => MaterialApp(
            title: Constants.appName,
            debugShowCheckedModeBanner: false,
            theme: ThemeConst.lightThemeData,
            navigatorKey: Routes.navigatorKey,
            onGenerateRoute: Routes.onGenerateRoute,
            home: const SplashScreen(),
            supportedLocales: supportedLocales,
            localizationsDelegates: const [
              AppLocalizationsDelegate(),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => AppListeners(child: child!),
          ),
        ),
      );
}

/// What the app as a whole does when the login or the call changes, whichever screen is showing.
class AppListeners extends StatelessWidget {
  const AppListeners({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MultiBlocListener(
        listeners: [
          BlocListener<AuthCubit, AuthState>(
            // A failed sign-in must not rebuild the page the person is typing on.
            listenWhen: (before, now) => switch (now) {
              AuthSignedIn _ => before is! AuthSignedIn,
              AuthSignedOut _ => before is AuthSignedIn || before is AuthUnknown,
              _ => false,
            },
            listener: (context, state) {
              if (state is AuthSignedIn) {
                context.read<LinkCubit>().connect();
                context.read<ConnectionsCubit>().load();
                unawaited(serviceLocator<PushManager>().start());
                Routes.navigatorKey.currentState!.pushNamedAndRemoveUntil(Routes.home, (_) => false);
              } else {
                unawaited(serviceLocator<PushManager>().stop());
                unawaited(context.read<LinkCubit>().disconnect());
                unawaited(context.read<CallCubit>().reset());
                unawaited(context.read<GroupCubit>().reset());
                context.read<ConnectionsCubit>().reset();
                Routes.navigatorKey.currentState!.pushNamedAndRemoveUntil(Routes.login, (_) => false);
              }
            },
          ),
          // A registration that failed while the network was down is tried again when the link is back.
          BlocListener<LinkCubit, LinkStatus>(
            listenWhen: (before, now) => now == LinkStatus.online,
            listener: (context, _) => unawaited(serviceLocator<PushManager>().retry()),
          ),
          BlocListener<CallCubit, CallState>(
            listenWhen: (before, now) => (before is CallIdle) != (now is CallIdle),
            listener: (context, state) {
              final navigator = Routes.navigatorKey.currentState!;
              if (state is CallIdle) {
                navigator.popUntil((route) => route.settings.name != Routes.call);
              } else {
                navigator.pushNamed(Routes.call);
              }
            },
          ),
          BlocListener<GroupCubit, GroupState>(
            listenWhen: (before, now) => (before.call is GroupIdle) != (now.call is GroupIdle),
            listener: (context, state) {
              final navigator = Routes.navigatorKey.currentState!;
              if (state.call is GroupIdle) {
                navigator.popUntil((route) => route.settings.name != Routes.group);
              } else {
                // A 1:1 call that becomes a group call leaves no screen behind it.
                navigator.pushNamedAndRemoveUntil(Routes.group, (route) => route.settings.name != Routes.call);
              }
            },
          ),
          // Mute or camera may have been changed before the other side could be told.
          BlocListener<CallCubit, CallState>(
            listenWhen: (before, now) => !_isActive(before) && _isActive(now),
            listener: (context, _) {
              final media = context.read<MediaCubit>().state;
              context.read<CallCubit>().sendPeerState(muted: media.muted, cameraOff: media.cameraOff);
            },
          ),
        ],
        child: CallDeviceWatcher(child: child),
      );

  static bool _isActive(CallState s) => s is CallOngoing && s.call.phase == CallPhase.active;
}
