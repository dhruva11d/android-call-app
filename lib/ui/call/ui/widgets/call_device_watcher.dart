import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/data_models/call/call_data.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/managers/device/device_platform.dart';
import '../../../../core/managers/push/incoming_call_notifier.dart';
import '../../../../localization/language/languages.dart';
import '../../cubit/call_cubit.dart';
import '../../cubit/group_cubit.dart';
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
  /// The name the running service shows; null while it is not running.
  String? _serviceTitle;
  bool _overLockScreen = false;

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
  void didChangeAppLifecycleState(AppLifecycleState state) => _apply();

  bool get _onScreen {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  /// A 1:1 call and a group call are never both there: the server allows one call per person.
  void _apply() {
    final call = context.read<CallCubit>().state;
    final group = context.read<GroupCubit>().state.call;
    _applyRinging(call, group);
    unawaited(_applyService(call, group));
    final busy = call is! CallIdle || group is! GroupIdle;
    if (busy != _overLockScreen) {
      _overLockScreen = busy;
      unawaited(_device.setCallOnLockScreen(busy));
    }
  }

  void _applyRinging(CallState state, GroupCall group) {
    final ringing = state is CallOngoing && state.call.incoming && state.call.phase == CallPhase.ringing
        ? state.call.id
        : group is GroupIncoming
            ? group.callId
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

  Future<void> _applyService(CallState state, GroupCall group) async {
    final title = state is CallOngoing && !(state.call.incoming && state.call.phase == CallPhase.ringing)
        ? state.call.peer.displayName
        : group is GroupIn
            ? Languages.of(context).groupCall
            : null;
    if (title == null) {
      final was = _serviceWanted;
      _serviceWanted = false;
      _serviceTitle = null;
      if (was) await _device.stopCallService();
      return;
    }
    _serviceWanted = true;
    // Starting it again only renames it: a 1:1 call that becomes a group call keeps running.
    if (_serviceTitle == title || !_onScreen) return;
    _serviceTitle = title; // before the await, so that two changes in a row do not start it twice
    final started = await _device.startCallService(title: title, text: Languages.of(context).callInProgress);
    if (!started) _serviceTitle = null;
  }

  @override
  Widget build(BuildContext context) => MultiBlocListener(
        listeners: [
          BlocListener<CallCubit, CallState>(listener: (_, _) => _apply()),
          BlocListener<GroupCubit, GroupState>(
            listenWhen: (before, now) => before.call != now.call || before.hasLocal != now.hasLocal,
            listener: (_, _) => _apply(),
          ),
          // The camera opening means the permissions are now granted: the service can start if it could not.
          BlocListener<MediaCubit, MediaState>(
            listenWhen: (before, now) => !before.hasLocal && now.hasLocal,
            listener: (_, _) => _apply(),
          ),
        ],
        child: widget.child,
      );
}
