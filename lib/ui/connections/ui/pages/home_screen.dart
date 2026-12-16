import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../../../core/events/events_client.dart';
import '../../../../localization/language/languages.dart';
import '../../../../utility/ui_util.dart';
import '../../../auth/cubit/auth_cubit.dart';
import '../../../call/cubit/call_cubit.dart';
import '../../../call/cubit/group_cubit.dart';
import '../../../call/ui/widgets/people_picker.dart';
import '../../cubit/connections_cubit.dart';
import '../../cubit/link_cubit.dart';
import '../widgets/full_screen_banner.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  Future<void> _showInvite(BuildContext context, String code) => showDialog<void>(
        context: context,
        builder: (dialog) {
          final languages = Languages.of(dialog);
          return AlertDialog(
            title: Text(languages.inviteCode),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SelectableText(code, style: Theme.of(dialog).textTheme.titleMedium),
                SizedBox(height: 12.h),
                Text(languages.inviteCodeHint),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: code));
                  if (dialog.mounted) UiUtils.showMessage(dialog, languages.copied);
                },
                child: Text(languages.copy),
              ),
              TextButton(onPressed: () => Navigator.pop(dialog), child: Text(languages.close)),
            ],
          );
        },
      );

  Future<void> _enterCode(BuildContext context) async {
    final connections = context.read<ConnectionsCubit>();
    final code = await showDialog<String>(context: context, builder: (_) => const _CodeDialog());
    if (code != null && code.isNotEmpty) await connections.redeem(code);
  }

  Future<void> _joinWithLink(BuildContext context) async {
    final group = context.read<GroupCubit>();
    final languages = Languages.of(context);
    final link = await showDialog<String>(
      context: context,
      builder: (_) => _CodeDialog(title: languages.joinWithLink, label: languages.pasteLink, action: languages.join),
    );
    if (link != null && link.isNotEmpty) await group.joinLink(link);
  }

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    final auth = context.watch<AuthCubit>().state;
    return MultiBlocListener(
      listeners: [
        BlocListener<ConnectionsCubit, ConnectionsState>(
          listenWhen: (a, b) => a.inviteCode != b.inviteCode && b.inviteCode != null,
          listener: (context, state) => _showInvite(context, state.inviteCode!),
        ),
        BlocListener<ConnectionsCubit, ConnectionsState>(
          listener: (context, state) {
            final result = state.connected;
            if (state.errorCode != null) {
              UiUtils.showMessage(context, languages.errorMessage(state.errorCode!));
            } else if (result != null) {
              final name = result.person.displayName;
              UiUtils.showMessage(context,
                  result.alreadyConnected ? languages.alreadyConnected(name) : languages.nowConnected(name));
            }
          },
        ),
        BlocListener<GroupCubit, GroupState>(
          listenWhen: (a, b) => a.call != b.call,
          listener: (context, state) {
            final call = state.call;
            if (call is GroupIdle && call.errorCode != null) {
              UiUtils.showMessage(context, languages.errorMessage(call.errorCode!));
            }
          },
        ),
        BlocListener<CallCubit, CallState>(
          listener: (context, state) {
            if (state is CallIdle && state.errorCode != null) {
              UiUtils.showMessage(context, languages.errorMessage(state.errorCode!));
            }
          },
        ),
      ],
      child: Scaffold(
        appBar: AppBar(
          title: Text(auth is AuthSignedIn ? auth.user.displayName : languages.people),
          actions: [
            IconButton(
              tooltip: languages.logout,
              icon: const Icon(Icons.logout),
              onPressed: () => context.read<AuthCubit>().logout(),
            ),
          ],
        ),
        body: Column(
          children: [
            const _LinkBanner(),
            const FullScreenBanner(),
            Expanded(
              child: BlocBuilder<ConnectionsCubit, ConnectionsState>(
                builder: (context, state) => RefreshIndicator(
                  onRefresh: context.read<ConnectionsCubit>().load,
                  child: ListView(
                    children: [
                      if (state.loading) const LinearProgressIndicator(),
                      if (state.people.isEmpty && !state.loading)
                        Padding(padding: EdgeInsets.all(24.r), child: Text(languages.noPeopleYet)),
                      for (final person in state.people)
                        ListTile(
                          title: Text(person.displayName),
                          leading: const CircleAvatar(child: Icon(Icons.person)),
                          trailing: IconButton.filled(
                            tooltip: languages.call,
                            icon: const Icon(Icons.videocam),
                            onPressed: () => context.read<CallCubit>().call(person),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            BlocBuilder<GroupCubit, GroupState>(
              buildWhen: (a, b) => a.enabled != b.enabled,
              builder: (context, state) => !state.enabled
                  ? const SizedBox.shrink()
                  : Wrap(alignment: WrapAlignment.center, children: [
                      TextButton.icon(
                        icon: const Icon(Icons.link),
                        label: Text(languages.joinWithLink),
                        onPressed: () => _joinWithLink(context),
                      ),
                      TextButton.icon(
                      icon: const Icon(Icons.groups),
                      label: Text(languages.newGroupCall),
                      onPressed: () async {
                        final group = context.read<GroupCubit>();
                        final ids = await pickPeople(context,
                            title: languages.newGroupCall, action: languages.call, atLeast: 2);
                        if (ids != null) await group.start(ids);
                      },
                    ),
                    ]),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.all(12.r),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => context.read<ConnectionsCubit>().createInvite(),
                        child: Text(languages.createInvite),
                      ),
                    ),
                    SizedBox(width: 12.w),
                    Expanded(
                      child: FilledButton(onPressed: () => _enterCode(context), child: Text(languages.enterInvite)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LinkBanner extends StatelessWidget {
  const _LinkBanner();

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    return BlocBuilder<LinkCubit, LinkStatus>(
      builder: (context, status) => switch (status) {
        LinkStatus.offline => MaterialBanner(content: Text(languages.offline), actions: const [SizedBox.shrink()]),
        LinkStatus.replaced => MaterialBanner(
            content: Text(languages.replaced),
            actions: [
              TextButton(onPressed: () => context.read<LinkCubit>().connect(), child: Text(languages.useHere)),
            ],
          ),
        _ => const SizedBox.shrink(),
      },
    );
  }
}

class _CodeDialog extends StatefulWidget {
  const _CodeDialog({this.title, this.label, this.action});

  /// Without these it asks for an invite code.
  final String? title;
  final String? label;
  final String? action;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    return AlertDialog(
      title: Text(widget.title ?? languages.enterInvite),
      content: TextField(
        controller: _code,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(labelText: widget.label ?? languages.inviteCode),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(languages.cancel)),
        FilledButton(
            onPressed: () => Navigator.pop(context, _code.text.trim()), child: Text(widget.action ?? languages.connect)),
      ],
    );
  }
}
