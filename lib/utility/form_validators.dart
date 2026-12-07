import '../localization/language/languages.dart';

/// Catches obvious mistakes before a request. The server still decides: these rules mirror its own.
class AppFormFieldValidator {
  static final _username = RegExp(r'^[a-z0-9_]{3,24}$');

  static String? username(String? value, Languages languages) =>
      _username.hasMatch((value ?? '').trim().toLowerCase()) ? null : languages.invalidUsername;

  static String? newPassword(String? value, Languages languages) {
    final length = (value ?? '').length;
    return length >= 10 && length <= 128 ? null : languages.invalidPassword;
  }

  static String? displayName(String? value, Languages languages) {
    final length = (value ?? '').trim().length;
    return length >= 1 && length <= 50 ? null : languages.invalidDisplayName;
  }

  static String? required(String? value, Languages languages) =>
      (value ?? '').isEmpty ? languages.required : null;
}
