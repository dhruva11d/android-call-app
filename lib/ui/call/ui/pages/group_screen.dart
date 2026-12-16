import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../core/const/constants.dart';
import '../../../../core/data_models/call/group_call.dart';
import '../../../../localization/language/languages.dart';
import '../../../../core/managers/e2ee/key_manager.dart';
import '../../../auth/cubit/auth_cubit.dart';
import '../../../connections/cubit/connections_cubit.dart';
import '../../../theme/theme_const.dart';
import '../../cubit/group_cubit.dart';
import '../../cubit/media_cubit.dart' show MediaStatus;
import '../widgets/lock_badge.dart';
import '../widgets/people_picker.dart';
import '../widgets/round_button.dart';

class GroupScreen extends StatefulWidget {
  const GroupScreen({super.key});

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  Timer? _closeTimer;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _closeSoonIfOver(context.read<GroupCubit>().state.call);
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    WakelockPlus.disable();
    super.dispose();
  }

  void _closeSoonIfOver(GroupCall call) {
    if (call is! GroupOver) return;
    final cubit = context.read<GroupCubit>();
    _closeTimer?.cancel();
    _closeTimer = Timer(Constants.endedScreenTime, cubit.dismiss);
  }

  @override
  Widget build(BuildContext context) {
    // The back button must not hide a call that is still running.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final cubit = context.read<GroupCubit>();
        cubit.state.showAll ? cubit.setShowAll(false) : cubit.dismiss();
      },
      child: BlocListener<GroupCubit, GroupState>(
        listenWhen: (before, now) => before.call is! GroupOver && now.call is GroupOver,
        listener: (_, state) => _closeSoonIfOver(state.call),
        child: Scaffold(
          backgroundColor: ThemeConst.callBackground,
          body: DefaultTextStyle(
            style: TextStyle(color: Colors.white, fontSize: 16.sp),
            child: SafeArea(
              child: BlocBuilder<GroupCubit, GroupState>(
                builder: (context, state) => switch (state.call) {
                  GroupIncoming c => _Ringing(c),
                  GroupIn c => _Talking(state, c),
                  GroupOver c => _Over(c),
                  GroupIdle _ => const SizedBox.expand(),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ringing extends StatelessWidget {
  const _Ringing(this.call);

  final GroupIncoming call;

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    final cubit = context.read<GroupCubit>();
    return Padding(
      padding: EdgeInsets.all(24.r),
      child: Column(
        children: [
          const Spacer(),
          Text(call.from, style: TextStyle(fontSize: 28.sp)),
          SizedBox(height: 8.h),
          Text(languages.groupIncoming(call.others - 1), textAlign: TextAlign.center),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              RoundButton(
                  icon: Icons.call_end, label: languages.decline, color: ThemeConst.hangUp, onTap: cubit.decline),
              RoundButton(icon: Icons.videocam, label: languages.accept, color: ThemeConst.accept, onTap: cubit.accept),
            ],
          ),
        ],
      ),
    );
  }
}

class _Over extends StatelessWidget {
  const _Over(this.call);

  final GroupOver call;

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(languages.endReason(call.reason)),
          SizedBox(height: 16.h),
          FilledButton(onPressed: context.read<GroupCubit>().dismiss, child: Text(languages.close)),
        ],
      ),
    );
  }
}

class _Talking extends StatelessWidget {
  const _Talking(this.state, this.call);

  final GroupState state;
  final GroupIn call;

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    final cubit = context.read<GroupCubit>();
    final auth = context.read<AuthCubit>().state;
    final me = auth is AuthSignedIn ? auth.user.id : null;
    final snapshot = call.snapshot;
    final host = snapshot != null && snapshot.hostId == me;
    final others = snapshot?.others(me) ?? const <Participant>[];
    final ringing = [for (final p in snapshot?.participants ?? const <Participant>[]) if (!p.joined) p.name];
    final shown = state.showAll ? [for (final p in others) p.userId] : state.view.visible;
    final hidden = state.showAll ? const <String>[] : state.view.overflow;
    final lock = context.watch<KeyManager>().state;
    final contacts = {for (final c in context.watch<ConnectionsCubit>().state.people) c.id};

    final tiles = <Widget>[
      for (final id in shown)
        if (snapshot?.of(id) case final Participant person when person.seat != null)
          _Tile(
            person: person,
            state: state,
            isHost: snapshot!.hostId == id,
            canRemove: host,
            // Somebody who is not a contact (they came by a link) cannot be vouched for.
            unverified: lock.status != LockStatus.none && !contacts.contains(id),
            cannotDecrypt: lock.cannot.contains(id),
          ),
      if (hidden.isNotEmpty) _More(count: hidden.length, speaker: snapshot?.of(state.view.speakerHidden ?? '')?.name),
    ];
    final notices = [
      if (state.media == MediaStatus.joining) languages.connecting,
      if (state.media == MediaStatus.retrying) languages.reconnecting,
      if (state.media == MediaStatus.denied) languages.mediaDenied,
      if (state.limited) languages.limitedNetwork,
      if (ringing.isNotEmpty) languages.ringingNames(ringing.join(', ')),
      if (call.someBusy) languages.someAreBusy,
      if (call.errorCode != null) languages.errorMessage(call.errorCode!),
    ];

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 12.w),
          child: Row(
            children: [
              Expanded(child: Text(languages.groupCallOf(others.length + 1))),
              if (hidden.isNotEmpty || state.showAll)
                TextButton(
                  onPressed: () => cubit.setShowAll(!state.showAll),
                  child: Text(state.showAll ? languages.back : languages.allPeople),
                ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (others.isEmpty)
                Center(child: Text(languages.waitingForOthers))
              else
                Padding(padding: EdgeInsets.all(4.r), child: state.showAll ? _everybody(tiles) : _grid(tiles)),
              Positioned(
                left: 12.w,
                top: 12.h,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LockBadge(nameOf: (id) => snapshot?.of(id)?.name ?? ''),
                    for (final n in notices) _Chip(n),
                  ],
                ),
              ),
              if (cubit.localView != null && !state.cameraOff)
                Positioned(right: 12.w, bottom: 12.h, width: 90.w, height: 126.h, child: cubit.localView!),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.all(8.r),
          child: Wrap(
            alignment: WrapAlignment.spaceEvenly,
            spacing: 10.w,
            runSpacing: 6.h,
            children: [
              RoundButton(
                icon: state.muted ? Icons.mic_off : Icons.mic,
                label: state.muted ? languages.unmute : languages.mute,
                onTap: cubit.toggleMute,
              ),
              RoundButton(
                icon: state.cameraOff ? Icons.videocam_off : Icons.videocam,
                label: state.cameraOff ? languages.cameraOn : languages.cameraOff,
                onTap: cubit.toggleCamera,
              ),
              RoundButton(icon: Icons.cameraswitch, label: languages.switchCamera, onTap: cubit.switchCamera),
              RoundButton(
                icon: Icons.person_add,
                label: languages.addPerson,
                onTap: () async {
                  final ids = await pickPeople(
                    context,
                    title: languages.addPerson,
                    action: languages.add,
                    already: {for (final p in snapshot?.participants ?? const <Participant>[]) p.userId},
                  );
                  if (ids != null) await cubit.invite(call.callId, ids);
                },
              ),
              if (host)
                RoundButton(icon: Icons.link, label: languages.inviteLink, onTap: () => _shareLink(context)),
              if (host)
                RoundButton(
                  icon: Icons.cancel,
                  label: languages.endForAll,
                  color: ThemeConst.hangUp,
                  onTap: () async {
                    if (await _sure(context, languages.endForAllQuestion, languages.endForAll)) await cubit.endForAll();
                  },
                ),
              if (state.media == MediaStatus.denied)
                RoundButton(icon: Icons.refresh, label: languages.tryAgain, onTap: cubit.retryMedia),
              RoundButton(icon: Icons.call_end, label: languages.leave, color: ThemeConst.hangUp, onTap: cubit.leave),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _shareLink(BuildContext context) async {
    final cubit = context.read<GroupCubit>();
    await cubit.setLink('on');
    if (!context.mounted || cubit.state.invite == null) return;
    await showDialog<void>(context: context, builder: (_) => BlocProvider.value(value: cubit, child: const _LinkDialog()));
    if (!cubit.isClosed) cubit.closeInvite();
  }

  /// One or two tiles are stacked; three or four make two rows of two.
  Widget _grid(List<Widget> tiles) {
    Widget row(List<Widget> cells) =>
        Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final c in cells) Expanded(child: c)]);
    final rows = tiles.length <= 2
        ? tiles
        : [row(tiles.sublist(0, 2)), row(tiles.sublist(2))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final r in rows) Expanded(child: r)],
    );
  }

  Widget _everybody(List<Widget> tiles) => GridView.count(crossAxisCount: 2, childAspectRatio: 3 / 4, children: tiles);
}

Future<bool> _sure(BuildContext context, String question, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        content: Text(question),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(Languages.of(dialog).cancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

class _LinkDialog extends StatelessWidget {
  const _LinkDialog();

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    return BlocBuilder<GroupCubit, GroupState>(
      builder: (context, state) {
        final cubit = context.read<GroupCubit>();
        final link = state.invite?.shared;
        return AlertDialog(
          title: Text(languages.inviteLink),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (link != null) SelectableText(link),
              SizedBox(height: 12.h),
              Text(languages.inviteLinkHint),
            ],
          ),
          actions: [
            if (link != null)
              TextButton(
                onPressed: () => Clipboard.setData(ClipboardData(text: link)),
                child: Text(languages.copy),
              ),
            TextButton(onPressed: () => cubit.setLink('reset'), child: Text(languages.newLink)),
            TextButton(onPressed: () => cubit.setLink('off'), child: Text(languages.turnOff)),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(languages.close)),
          ],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.person,
    required this.state,
    required this.isHost,
    required this.canRemove,
    required this.unverified,
    required this.cannotDecrypt,
  });

  final bool unverified;
  final bool cannotDecrypt;

  /// The viewer is the host.
  final bool canRemove;

  final Participant person;
  final GroupState state;
  final bool isHost;

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    final cubit = context.read<GroupCubit>();
    final speaking = state.speaking(person.userId);
    final picture = person.cameraOff ? null : cubit.seatView(person.seat!);
    final label = [
      person.name,
      if (person.muted) languages.mutedTag,
      if (state.pinned == person.userId) languages.pinnedTag,
      if (isHost) languages.hostTag,
      if (unverified) languages.notVerifiedTag,
    ].join(' · ');
    return Semantics(
      label: speaking ? languages.isSpeaking(label) : label,
      button: true,
      child: GestureDetector(
        onTap: () => cubit.togglePin(person.userId),
        onLongPress: !canRemove
            ? null
            : () async {
                if (await _sure(context, '${person.name}?', languages.removeFromCall)) {
                  await cubit.remove(person.userId);
                }
              },
        child: Container(
          margin: EdgeInsets.all(3.r),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(10.r)),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10.r),
            border: Border.all(color: speaking ? Colors.greenAccent : Colors.transparent, width: 3),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              picture ??
                  Center(
                    child: CircleAvatar(
                      radius: 32.r,
                      child: Text(person.name.characters.take(2).toString().toUpperCase()),
                    ),
                  ),
              if (cannotDecrypt)
                ColoredBox(color: Colors.black87, child: Center(child: Text(languages.cantDecrypt)))
              else if (person.lost)
                ColoredBox(color: Colors.black54, child: Center(child: Text(languages.reconnecting))),
              Positioned(left: 6.w, bottom: 6.h, right: 6.w, child: Align(alignment: Alignment.bottomLeft, child: _Chip(label))),
            ],
          ),
        ),
      ),
    );
  }
}

class _More extends StatelessWidget {
  const _More({required this.count, this.speaker});

  final int count;

  /// Somebody speaking who has no tile.
  final String? speaker;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => context.read<GroupCubit>().setShowAll(true),
        child: Container(
          margin: EdgeInsets.all(3.r),
          decoration: BoxDecoration(
            color: Colors.white12,
            borderRadius: BorderRadius.circular(10.r),
            border: Border.all(color: speaker != null ? Colors.greenAccent : Colors.transparent, width: 3),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('+$count', style: TextStyle(fontSize: 28.sp)),
              if (speaker != null) Text(Languages.of(context).isSpeaking(speaker!), textAlign: TextAlign.center),
            ],
          ),
        ),
      );
}

class _Chip extends StatelessWidget {
  const _Chip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: EdgeInsets.only(bottom: 4.h),
        padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 3.h),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6.r)),
        child: Text(text, style: TextStyle(fontSize: 13.sp), overflow: TextOverflow.ellipsis),
      );
}
