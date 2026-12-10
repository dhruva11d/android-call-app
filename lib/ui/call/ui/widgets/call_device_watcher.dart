import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/data_models/call/call_data.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/managers/device/device_platform.dart';
import '../../../../core/managers/push/incoming_call_notifier.dart';
import '../../../../localization/language/languages.dart';
import '../../cubit/call_cubit.dart';
import '../../cubit/media_cubit.dart';

/// Keeps what Android does in step with the call.
///
/// Ringing: while the app is on screen it plays the ringtone itself and removes the notification; while it
/// is not, the notification from the push rings and this stays silent.
///
/// A call made or accepted gets the call service, which Android only lets start while the app is on screen.
class CallDeviceWatcher extends StatefulWidget {
  const CallDeviceWatcher({super.key, required this.child});

  final Widget child;

  @override
  State<CallDeviceWatcher> createState() => _CallDeviceWatcherState();
}

class _CallDeviceWatcherState extends State<CallDeviceWatcher> with WidgetsBindingObserver {
  String? _ringingCall;
  bool _playing = false;
  bool _serviceWanted = false;
  bool _serviceStarted = false;

  DevicePlatform get _device => serviceLocator<DevicePlatform>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _apply(context.read<CallCubit>().state);

  bool get _onScreen {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  void _apply(CallState state) {
    _applyRinging(state);
    unawaited(_applyService(state));
  }

  void _applyRinging(CallState state) {
    final ringing = state is CallOngoing && state.call.incoming && state.call.phase == CallPhase.ringing
        ? state.call.id
        : null;
    final notifier = serviceLocator<IncomingCallNotifier>();

    // The call that stopped ringing, or the one whose screen is now in front of the person.
    final done = ringing != _ringingCall ? _ringingCall : null;
    if (done != null) unawaited(notifier.cancel(done));
    if (ringing != null && _onScreen) unawaited(notifier.cancel(ringing));
    _ringingCall = ringing;

    final play = ringing != null && _onScreen;
    if (play == _playing) return;
    _playing = play;
    unawaited(play ? _device.startRinging() : _device.stopRinging());
  }

  Future<void> _applyService(CallState state) async {
    final ongoing = state is CallOngoing && !(state.call.incoming && state.call.phase == CallPhase.ringing)
        ? state.call
        : null;
    final wanted = ongoing != null;
    if (!wanted) {
      final was = _serviceWanted;
      _serviceWanted = _serviceStarted = false;
      if (was) await _device.stopCallService();
      return;
    }
    _serviceWanted = true;
    if (_serviceStarted || !_onScreen) return;
    _serviceStarted = true; // before the await, so that two changes in a row do not start it twice
    final started =
        await _device.startCallService(title: ongoing.peer.displayName, text: Languages.of(context).callInProgress);
    if (!started) _serviceStarted = false;
  }

  @override
  Widget build(BuildContext context) => MultiBlocListener(
        listeners: [
          BlocListener<CallCubit, CallState>(listener: (context, state) => _apply(state)),
          // Only on a change, so that a cold start from a locked phone is not hidden before the call is loaded.
          BlocListener<CallCubit, CallState>(
            listenWhen: (before, now) => (before is CallIdle) != (now is CallIdle),
            listener: (context, state) => unawaited(_device.setCallOnLockScreen(state is! CallIdle)),
          ),
          // The camera opening means the permissions are now granted: the service can start if it could not.
          BlocListener<MediaCubit, MediaState>(
            listenWhen: (before, now) => !before.hasLocal && now.hasLocal,
            listener: (context, _) => unawaited(_applyService(context.read<CallCubit>().state)),
          ),
        ],
        child: widget.child,
      );
}
