import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../../../core/managers/e2ee/key_manager.dart';
import '../../../../localization/language/languages.dart';

/// What this phone itself knows about the call's encryption. Nothing is shown for a call that is not encrypted.
class LockBadge extends StatelessWidget {
  const LockBadge({super.key, required this.nameOf});

  final String Function(String userId) nameOf;

  @override
  Widget build(BuildContext context) => BlocBuilder<KeyManager, Lock>(
        builder: (context, lock) {
          if (lock.status == LockStatus.none) return const SizedBox.shrink();
          final languages = Languages.of(context);
          String names(List<String> ids) => ids.map(nameOf).join(', ');
          final text = switch (lock.status) {
            LockStatus.encrypted => languages.endToEndEncrypted,
            LockStatus.unverified => languages.securityKeyChanged(names(lock.changed)),
            LockStatus.cannotDecrypt => languages.cannotDecryptFrom(names(lock.cannot)),
            _ => languages.securing,
          };
          final code = lock.code;
          return Container(
            margin: EdgeInsets.only(top: 4.h, bottom: 4.h),
            padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 3.h),
            constraints: BoxConstraints(maxWidth: 260.w),
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6.r)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: TextStyle(fontSize: 13.sp)),
                if (code != null || lock.status == LockStatus.unverified)
                  Wrap(
                    children: [
                      if (code != null)
                        TextButton(onPressed: () => _show(context, code), child: Text(languages.securityCode)),
                      if (lock.status == LockStatus.unverified)
                        TextButton(onPressed: context.read<KeyManager>().accept, child: Text(languages.continueCall)),
                    ],
                  ),
              ],
            ),
          );
        },
      );

  Future<void> _show(BuildContext context, String code) => showDialog<void>(
        context: context,
        builder: (dialog) {
          final languages = Languages.of(dialog);
          return AlertDialog(
            title: Text(languages.securityCode),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SelectableText(code, style: TextStyle(fontSize: 20.sp, fontFamily: 'monospace')),
                SizedBox(height: 12.h),
                Text(languages.securityCodeHint),
              ],
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text(languages.close))],
          );
        },
      );
}
