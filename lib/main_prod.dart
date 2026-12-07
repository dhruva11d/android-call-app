import 'config/environment/build_types.dart';
import 'config/environment/environment.dart';
import 'runner.dart';

/// Entry point for the app people use. It has no default server: build with --dart-define=CALL_SERVER=...
void main() {
  run(const Environment(
    buildType: BuildType.prod,
    serverUrl: String.fromEnvironment('CALL_SERVER'),
  )).ignore();
}
