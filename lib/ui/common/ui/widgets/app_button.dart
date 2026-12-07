import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

class AppButton extends StatelessWidget {
  const AppButton({super.key, required this.label, required this.onTap, this.isBusy = false});

  final String label;
  final VoidCallback onTap;
  final bool isBusy;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: 48.h,
        child: FilledButton(
          onPressed: isBusy ? null : onTap,
          child: isBusy
              ? SizedBox.square(dimension: 20.r, child: const CircularProgressIndicator(strokeWidth: 2))
              : Text(label),
        ),
      );
}
