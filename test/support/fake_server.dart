import 'dart:async';
import 'dart:convert';

import 'package:call_app/core/data_models/error/app_exceptions.dart';
import 'package:call_app/core/events/events_client.dart';

class FakeSocket implements EventSocket {
  final _incoming = StreamController<String>();

  /// Everything the app sent on this socket, oldest first.
  final sent = <Map<String, dynamic>>[];
  bool closed = false;

  @override
  int? closeCode;

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  void send(String data) => sent.add(jsonDecode(data) as Map<String, dynamic>);

  @override
  Future<void> close() async {
    closed = true;
    if (!_incoming.isClosed) unawaited(_incoming.close());
  }

  void deliver(Map<String, Object?> message) => _incoming.add(jsonEncode({'v': 1, ...message}));

  void drop([int code = 1006]) {
    closeCode = code;
    unawaited(_incoming.close());
  }

  List<Map<String, dynamic>> ofType(String type) => [for (final m in sent) if (m['type'] == type) m];

  Map<String, dynamic> last(String type) => ofType(type).last;
}

class FakeServer {
  final sockets = <FakeSocket>[];
  bool down = false;

  FakeSocket get socket => sockets.last;

  Future<EventSocket> connect(Uri url) async {
    if (down) throw const NetworkException();
    final socket = FakeSocket();
    sockets.add(socket);
    return socket;
  }

  EventsClient client({
    Future<bool> Function()? stillSignedIn,
    Duration pingEvery = const Duration(minutes: 1),
    Duration silenceLimit = const Duration(minutes: 1),
    Duration replyTimeout = const Duration(milliseconds: 500),
  }) =>
      EventsClient(
        url: Uri.parse('ws://test/v1/events'),
        accessToken: () async => 'access-1',
        stillSignedIn: stillSignedIn ?? () async => true,
        connector: connect,
        pingEvery: pingEvery,
        silenceLimit: silenceLimit,
        replyTimeout: replyTimeout,
        backoff: const [Duration(milliseconds: 5)],
      );

  /// Starts [client] and answers its hello.
  Future<void> bringOnline(EventsClient client, {Map<String, Object?>? openCall}) async {
    client.start();
    await settle();
    socket.deliver({'type': 'hello.ok', 'open_call': openCall});
    await settle();
  }
}

Future<void> settle([int milliseconds = 1]) => Future<void>.delayed(Duration(milliseconds: milliseconds));
