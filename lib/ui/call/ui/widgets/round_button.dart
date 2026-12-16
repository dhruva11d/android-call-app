import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

/// A call control: a round button with its name under it.
class RoundButton extends StatelessWidget {
  const RoundButton({super.key, required this.icon, required this.label, required this.onTap, this.color});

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
