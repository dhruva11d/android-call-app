import 'config/environment/build_types.dart';
import 'config/environment/environment.dart';
import 'runner.dart';

/// Entry point for development. The server address can be changed with --dart-define=CALL_SERVER=...
void main() {
  run(const Environment(
    buildType: BuildType.dev,
    serverUrl: String.fromEnvironment('CALL_SERVER', defaultValue: 'http://127.0.0.1:8099'),
  )).ignore();
}
