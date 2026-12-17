import 'package:get_it/get_it.dart';

import '../../config/environment/environment.dart';
import '../../ui/auth/cubit/auth_cubit.dart';
import '../../ui/call/cubit/call_cubit.dart';
import '../../ui/call/cubit/group_cubit.dart';
import '../../ui/call/cubit/media_cubit.dart';
import '../../ui/connections/cubit/connections_cubit.dart';
import '../../ui/connections/cubit/link_cubit.dart';
import '../data_models/error/app_exceptions.dart';
import '../datasource/local/local_datasource.dart';
import '../datasource/local/local_datasource_implementation.dart';
import '../datasource/remote/remote_datasource.dart';
import '../datasource/remote/remote_datasource_implementation.dart';
import '../events/events_client.dart';
import '../http_client/dio_client.dart';
import '../managers/device/device_platform.dart';
import '../managers/e2ee/frames.dart';
import '../managers/e2ee/key_manager.dart';
import '../managers/e2ee/key_store.dart';
import '../managers/media/sfu_client.dart';
import '../managers/media/webrtc_group_engine.dart';
import '../managers/media/webrtc_media_engine.dart';
import '../managers/push/incoming_call_notifier.dart';
import '../managers/push/push_gateway.dart';
import '../managers/push/push_manager.dart';
import '../managers/session/session_manager.dart';
import '../repository/repository.dart';
import '../repository/repository_implementation.dart';

final GetIt serviceLocator = GetIt.instance;

void setUpServiceLocator(Environment env) {
  serviceLocator
    ..registerSingleton<Environment>(env)
    ..registerLazySingleton<DioClient>(() => DioClient(baseUrl: env.serverUrl))
    ..registerLazySingleton<RemoteDatasource>(() => RemoteDatasourceImpl(client: serviceLocator()))
    ..registerLazySingleton<LocalDatasource>(LocalDatasourceImpl.new)
    ..registerLazySingleton<SessionManager>(() => SessionManager(serviceLocator(), serviceLocator()))
    ..registerLazySingleton<AppRepository>(
        () => RepositoryImpl(remoteDatasource: serviceLocator(), sessionManager: serviceLocator()))
    ..registerLazySingleton<EventsClient>(() {
      final repository = serviceLocator<AppRepository>();
      return EventsClient(
        url: env.eventsUrl,
        accessToken: repository.accessToken,
        stillSignedIn: () => _stillSignedIn(repository),
        hello: () async {
          final mine = await serviceLocator<KeyStore>().identity();
          return mine == null ? const {} : {'caps': const ['group', 'e2ee'], 'device_id': mine.deviceId};
        },
      );
    })
    ..registerLazySingleton<KeyStore>(() => KeyStore(repository: serviceLocator()))
    ..registerLazySingleton<NativeFrames>(NativeFrames.new)
    ..registerLazySingleton<KeyManager>(() {
      final repository = serviceLocator<AppRepository>();
      final store = serviceLocator<KeyStore>();
      return KeyManager(
        events: serviceLocator(),
        identity: store.identity,
        keysOf: repository.e2eeKeys,
        pins: store,
        memory: store,
        frames: serviceLocator<NativeFrames>(),
        me: () => repository.currentSession?.user.id,
      );
    })
    ..registerLazySingleton<DevicePlatform>(AndroidDevicePlatform.new)
    ..registerLazySingleton<PushGateway>(FirebasePushGateway.new)
    ..registerLazySingleton<IncomingCallNotifier>(LocalIncomingCallNotifier.new)
    ..registerLazySingleton<PushManager>(() => PushManager(gateway: serviceLocator(), repository: serviceLocator()))
    ..registerLazySingleton<SfuClient>(() => SfuClient(serviceLocator()))
    ..registerLazySingleton<MediaCubit>(() => MediaCubit(
          sfu: serviceLocator(),
          createEngine: (encrypted) => WebRtcMediaEngine(frames: encrypted ? serviceLocator<NativeFrames>() : null),
        ))
    ..registerLazySingleton<GroupCubit>(() => GroupCubit(
          events: serviceLocator(),
          sfu: serviceLocator(),
          createEngine: (encrypted) => WebRtcGroupEngine(frames: encrypted ? serviceLocator<NativeFrames>() : null),
          keys: serviceLocator(),
          me: () {
            final auth = serviceLocator<AuthCubit>().state;
            return auth is AuthSignedIn ? auth.user.id : null;
          },
        ))
    ..registerLazySingleton<CallCubit>(() {
      final media = serviceLocator<MediaCubit>();
      final call = CallCubit(
          repository: serviceLocator(), events: serviceLocator(), media: media, keys: serviceLocator());
      media.onNeedTicket = call.renewMedia;
      call.onUpgrade = () => serviceLocator<GroupCubit>()
          .carryOver(muted: media.state.muted, cameraOff: media.state.cameraOff);
      return call;
    })
    ..registerLazySingleton<AuthCubit>(() => AuthCubit(serviceLocator()))
    ..registerLazySingleton<ConnectionsCubit>(() => ConnectionsCubit(serviceLocator()))
    ..registerLazySingleton<LinkCubit>(() => LinkCubit(serviceLocator()));
}

/// The socket refused the login. Any signed-in request settles it: a dead login ends the session.
Future<bool> _stillSignedIn(AppRepository repository) async {
  try {
    await repository.connections();
  } on SignedOutException {
    return false;
  } on ApiException {
    return true;
  }
  return true;
}
