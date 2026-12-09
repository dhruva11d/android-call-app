# Call app

1:1 video calls on Android, against the call server in `D:\webrtc-call-app` (protocol: `docs/PROTOCOL.md` there).

## Layout

```
lib/
  main_dev.dart, main_prod.dart   entry points; each builds an Environment
  runner.dart                     app start, providers, app-wide navigation
  config/environment/             build type and server address
  core/
    di/                           get_it registrations
    router/                       named routes
    http_client/                  dio wrapper
    datasource/{remote,local}/    server API, encrypted login storage
    repository/                   what cubits use
    managers/{session,media}/     tokens; WebRTC and media server
    events/                       the WebSocket to the server
    data_models/                  plain classes
    logger/                       the only way to log
  ui/<feature>/{cubit,ui/pages}   auth, connections, call
  ui/common/ui/widgets/           shared widgets
  localization/                   every text the user sees
  utility/                        validators, small UI helpers
test/                             mirrors lib/
```

## Rules

- Widgets talk to cubits, cubits to `AppRepository` or `EventsClient`. No widget makes a request.
- The server decides what a call is. A cubit sends a request and shows the answer.
- Each cubit has its state in a `part` file. Equatable `props` list every field.
- Cubits report error **codes**; `Languages` turns them into text.
- Never log a token, password, invite code or SDP. Nothing secret goes in the code or in `--dart-define`: an APK can be read.
- Comments say why, and only where the reason is not obvious.

## Commands

```
flutter analyze
flutter test
flutter run -t lib/main_dev.dart
powershell -ExecutionPolicy Bypass -File build-apk.ps1
```

`build-apk.ps1` writes `dist\call-tailnet.apk` (add `-Install` to put it on USB phones). Do not share the APK under `build\`: every run overwrites it.

The test against a real server is skipped unless you give it one:

```
flutter test test/live --dart-define=CALL_TEST_SERVER=http://127.0.0.1:8099
```

## Push (Firebase)

`android/app/google-services.json` is not in git (it names the Firebase project). Without it the build fails. Create it with `firebase apps:sdkconfig ANDROID <app id> --project <project> --out android/app/google-services.json`. Do not upgrade `firebase_messaging` to 17 yet: it hands out a Firebase installation ID instead of the token the server's push sender is tested with.
