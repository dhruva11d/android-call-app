import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

class AppTextField extends StatelessWidget {
  const AppTextField({
    super.key,
    required this.controller,
    required this.label,
    this.validator,
    this.isSecret = false,
    this.textInputAction = TextInputAction.next,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? Function(String?)? validator;
  final bool isSecret;
  final TextInputAction textInputAction;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: 12.h),
        child: TextFormField(
          controller: controller,
          validator: validator,
          obscureText: isSecret,
          // A password must not reach the keyboard's dictionary, and usernames are not words.
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: textInputAction,
          onFieldSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
          decoration: InputDecoration(labelText: label),
        ),
      );
}
