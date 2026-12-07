import 'build_types.dart';

/// Only values known at build time. No secrets: everything here can be read out of the APK.
class Environment {
  const Environment({required this.buildType, required this.serverUrl});

  final BuildType buildType;

  /// Where the call server is, for example `http://100.64.0.1:8099`.
  final String serverUrl;

  bool get isDev => buildType == BuildType.dev;

  Uri get eventsUrl => Uri.parse('${serverUrl.replaceFirst(RegExp('^http'), 'ws')}/v1/events');
}
