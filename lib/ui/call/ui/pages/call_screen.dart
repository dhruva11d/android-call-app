import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../core/const/constants.dart';
import '../../../../core/data_models/call/call_data.dart';
import '../../../../localization/language/languages.dart';
import '../../../theme/theme_const.dart';
import '../../cubit/call_cubit.dart';
import '../../cubit/media_cubit.dart';
import '../widgets/stats_panel.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({super.key});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _closeTimer;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    // The call may already be over when this screen opens, for example "they are in another call".
    _closeSoonIfOver(context.read<CallCubit>().state);
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    WakelockPlus.disable();
    super.dispose();
  }

  /// A finished call leaves the screen by itself, so the person who did not hang up is not left on it.
  void _closeSoonIfOver(CallState state) {
    if (state is! CallOver) return;
    final cubit = context.read<CallCubit>();
    _closeTimer?.cancel();
    _closeTimer = Timer(Constants.endedScreenTime, cubit.dismiss);
  }

  @override
  Widget build(BuildContext context) {
    // The back button must not hide a call that is still running.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.read<CallCubit>().dismiss();
      },
      child: BlocListener<CallCubit, CallState>(
        listenWhen: (before, now) => before is! CallOver && now is CallOver,
        listener: (_, state) => _closeSoonIfOver(state),
        child: Scaffold(
          backgroundColor: ThemeConst.callBackground,
          body: DefaultTextStyle(
            style: TextStyle(color: Colors.white, fontSize: 16.sp),
            child: BlocBuilder<CallCubit, CallState>(
              builder: (context, call) => BlocBuilder<MediaCubit, MediaState>(
                builder: (context, media) => _body(context, call, media),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, CallState state, MediaState media) {
    final languages = Languages.of(context);
    final cubit = context.read<MediaCubit>();
    final data = switch (state) {
      CallOngoing s => s.call,
      CallOver s => s.call,
      _ => null,
    };
    final name = switch (state) {
      CallStarting s => s.peer.displayName,
      _ => data?.peer.displayName ?? '',
    };
    return Stack(
      fit: StackFit.expand,
      children: [
        if (cubit.remoteView != null && !(data?.peerCameraOff ?? false)) cubit.remoteView!,
        SafeArea(
          child: Padding(
            padding: EdgeInsets.all(16.r),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: TextStyle(fontSize: 24.sp)),
                          Text(_status(languages, state, media)),
                          if (data?.peerMuted ?? false) Text(languages.peerMuted),
                          if (data?.peerCameraOff ?? false) Text(languages.peerCameraOff),
                          if (media.status == MediaStatus.denied) Text(languages.mediaDenied),
                          if (state is CallOngoing && state.errorCode != null)
                            Text(languages.errorMessage(state.errorCode!)),
                        ],
                      ),
                    ),
                    if (cubit.localView != null && !media.cameraOff)
                      SizedBox(width: 100.w, height: 140.h, child: cubit.localView),
                  ],
                ),
                const Spacer(),
                if (state is CallOngoing) const StatsPanel(),
                _actions(context, state, media),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _status(Languages languages, CallState state, MediaState media) => switch (state) {
        CallStarting _ => languages.calling,
        CallOver s => languages.endReason(s.reason),
        CallOngoing s => switch (s.call.phase) {
            CallPhase.ringing =>
              s.call.incoming ? languages.incomingCall : (s.call.peerRinging ? languages.ringing : languages.calling),
            CallPhase.connecting => languages.connecting,
            CallPhase.reconnecting => languages.reconnecting,
            CallPhase.active => media.status == MediaStatus.retrying ? languages.reconnecting : languages.inCall,
            CallPhase.ended => languages.endReason(null),
          },
        CallIdle _ => '',
      };

  Widget _actions(BuildContext context, CallState state, MediaState media) {
    final languages = Languages.of(context);
    final call = context.read<CallCubit>();
    final cubit = context.read<MediaCubit>();

    if (state is CallOver) {
      return FilledButton(onPressed: call.dismiss, child: Text(languages.close));
    }
    if (state is CallOngoing && state.call.incoming && state.call.phase == CallPhase.ringing) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _RoundButton(icon: Icons.call_end, label: languages.decline, color: ThemeConst.hangUp, onTap: call.decline),
          _RoundButton(icon: Icons.videocam, label: languages.accept, color: ThemeConst.accept, onTap: call.accept),
        ],
      );
    }
    void toggle(VoidCallback change) {
      change();
      call.sendPeerState(muted: cubit.state.muted, cameraOff: cubit.state.cameraOff);
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundButton(
          icon: media.muted ? Icons.mic_off : Icons.mic,
          label: media.muted ? languages.unmute : languages.mute,
          onTap: () => toggle(cubit.toggleMute),
        ),
        _RoundButton(
          icon: media.cameraOff ? Icons.videocam_off : Icons.videocam,
          label: media.cameraOff ? languages.cameraOn : languages.cameraOff,
          onTap: () => toggle(cubit.toggleCamera),
        ),
        _RoundButton(icon: Icons.cameraswitch, label: languages.switchCamera, onTap: cubit.switchCamera),
        _RoundButton(icon: Icons.call_end, label: languages.hangUp, color: ThemeConst.hangUp, onTap: call.hangUp),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap, this.color});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.filled(
            tooltip: label,
            iconSize: 30.r,
            padding: EdgeInsets.all(14.r),
            style: IconButton.styleFrom(backgroundColor: color ?? Colors.white24, foregroundColor: Colors.white),
            icon: Icon(icon),
            onPressed: onTap,
          ),
          SizedBox(height: 4.h),
          Text(label, style: TextStyle(fontSize: 12.sp)),
        ],
      );
}
