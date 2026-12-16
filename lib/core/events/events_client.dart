import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../data_models/error/app_exceptions.dart';
import '../logger/logger.dart';

/// One open socket. The app uses [WebSocketEventSocket]; tests use a fake.
abstract class EventSocket {
  Stream<String> get messages;
  void send(String data);
  Future<void> close();

  /// Set once [messages] is done.
  int? get closeCode;
}

typedef SocketConnector = Future<EventSocket> Function(Uri url);

class WebSocketEventSocket implements EventSocket {
  WebSocketEventSocket._(this._channel);

  static Future<EventSocket> connect(Uri url) async {
    final channel = WebSocketChannel.connect(url);
    try {
      await channel.ready.timeout(const Duration(seconds: 10));
    } catch (e) {
      throw NetworkException(e);
    }
    return WebSocketEventSocket._(channel);
  }

  final WebSocketChannel _channel;

  @override
  Stream<String> get messages => _channel.stream.where((m) => m is String).cast<String>();

  @override
  void send(String data) => _channel.sink.add(data);

  @override
  Future<void> close() => _channel.sink.close();

  @override
  int? get closeCode => _channel.closeCode;
}

enum LinkStatus {
  offline,
  connecting,
  online,

  /// The same account connected from somewhere else: this phone stops, it does not fight for the line.
  replaced,

  /// The login is dead: the app goes to sign-in.
  signedOut,
}

String newRequestId() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// Keeps one authenticated socket to `/v1/events` and reconnects when it drops. It stores no call state:
/// every connection starts with the server's snapshot (`hello.ok`), which is the truth.
class EventsClient {
  EventsClient({
    required this.url,
    required this.accessToken,
    required this.stillSignedIn,
    this.hello,
    SocketConnector? connector,
    this.pingEvery = const Duration(seconds: 15),
    this.silenceLimit = const Duration(seconds: 35),
    this.replyTimeout = const Duration(seconds: 10),
    this.backoff = const [
      Duration(milliseconds: 500),
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
    ],
  }) : _connect = connector ?? WebSocketEventSocket.connect;

  final Uri url;

  /// A valid access token, refreshed if needed.
  final Future<String> Function() accessToken;

  /// Asked when the server refuses the socket's login: false means sign out.
  final Future<bool> Function() stillSignedIn;

  /// What this app adds to `hello`: its capabilities and its encryption device.
  final Future<Map<String, Object?>> Function()? hello;

  final SocketConnector _connect;
  final Duration pingEvery;
  final Duration silenceLimit;
  final Duration replyTimeout;
  final List<Duration> backoff;

  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  final _status = StreamController<LinkStatus>.broadcast();
  final _waiting = <String, Completer<Map<String, dynamic>>>{};

  LinkStatus _current = LinkStatus.offline;
  EventSocket? _socket;
  StreamSubscription<String>? _subscription;
  Timer? _ping;
  Timer? _retry;
  DateTime _lastHeard = DateTime.now();
  int _attempt = 0;
  bool _running = false;

  /// Bumped on every connect and stop, so that events from an abandoned socket are ignored.
  int _generation = 0;

  Stream<Map<String, dynamic>> get messages => _messages.stream;
  Stream<LinkStatus> get status => _status.stream;
  LinkStatus get currentStatus => _current;

  void start() {
    if (_running) return;
    _running = true;
    _attempt = 0;
    unawaited(_open());
  }

  Future<void> stop() async {
    _running = false;
    await _drop();
    _set(LinkStatus.offline);
  }

  Future<void> dispose() async {
    await stop();
    await _messages.close();
    await _status.close();
  }

  /// Sends a request and returns the server's answer, which is the call as it really is. Throws
  /// [EventError] if the server refuses and [NotOnlineException] if no answer can arrive.
  Future<Map<String, dynamic>> request(String type, Map<String, Object?> fields, {String? id}) {
    final requestId = id ?? newRequestId();
    if (_current != LinkStatus.online) return Future.error(const NotOnlineException());
    final completer = _waiting[requestId] = Completer<Map<String, dynamic>>();
    send(type, {...fields, 'id': requestId});
    return completer.future.timeout(replyTimeout, onTimeout: () {
      _waiting.remove(requestId);
      throw const NotOnlineException();
    });
  }

  /// Sends a message that has no direct answer. Dropped silently when there is no socket.
  void send(String type, Map<String, Object?> fields) {
    if (_current != LinkStatus.online) return;
    _socket?.send(jsonEncode({'v': 1, 'type': type, ...fields}));
  }

  Future<void> _open() async {
    if (!_running) return;
    final generation = ++_generation;
    _set(LinkStatus.connecting);
    try {
      final token = await accessToken();
      var extra = const <String, Object?>{};
      if (hello != null) {
        try {
          extra = await hello!().timeout(replyTimeout);
        } catch (e) {
          // Without it calls still work, only unencrypted ones.
          Logger.log(tag: LogTag.events, message: 'hello without encryption: ${e.runtimeType}');
        }
        if (generation != _generation) return;
      }
      final socket = await _connect(url);
      if (generation != _generation) {
        unawaited(socket.close());
        return;
      }
      _socket = socket;
      _lastHeard = DateTime.now();
      _subscription = socket.messages.listen(
        (data) => _onMessage(generation, data),
        onError: (Object _) {},
        onDone: () => _onClosed(generation, socket.closeCode),
      );
      socket.send(jsonEncode({'v': 1, 'type': 'hello', 'access_token': token, 'caps': const ['group'], ...extra}));
      _ping = Timer.periodic(pingEvery, (_) => _onPingTime(generation));
    } on SignedOutException {
      _running = false;
      _set(LinkStatus.signedOut);
    } on NetworkException {
      if (generation == _generation) _scheduleRetry();
    } on ApiException {
      if (generation == _generation) _scheduleRetry();
    }
  }

  void _onMessage(int generation, String data) {
    if (generation != _generation) return;
    _lastHeard = DateTime.now();
    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    final type = decoded['type'];
    if (type == 'pong') return;
    if (type == 'hello.ok') {
      _attempt = 0;
      _set(LinkStatus.online);
    }
    final replyTo = decoded['reply_to'];
    if (replyTo is String) {
      final waiting = _waiting.remove(replyTo);
      if (type == 'error') {
        waiting?.completeError(EventError(decoded['code'] as String? ?? 'unknown'));
      } else {
        waiting?.complete(decoded);
      }
    }
    _messages.add(decoded);
  }

  void _onPingTime(int generation) {
    if (generation != _generation) return;
    // A socket can be dead without saying so: a phone that changed network never gets a close.
    if (DateTime.now().difference(_lastHeard) > silenceLimit) {
      unawaited(_drop().then((_) => _scheduleRetry()));
      return;
    }
    send('ping', const {});
  }

  Future<void> _onClosed(int generation, int? code) async {
    if (generation != _generation) return;
    await _drop();
    if (!_running) return;
    final afterDrop = _generation;
    if (code == 4001) {
      _running = false;
      _set(LinkStatus.replaced);
      return;
    }
    if (code == 4401) {
      bool alive;
      try {
        alive = await stillSignedIn();
      } on NetworkException {
        alive = true;
      } on SignedOutException {
        alive = false;
      }
      if (afterDrop != _generation) return; // stopped or restarted while we were asking
      if (!alive) {
        _running = false;
        _set(LinkStatus.signedOut);
        return;
      }
    }
    _scheduleRetry();
  }

  Future<void> _drop() async {
    _generation++;
    _ping?.cancel();
    _retry?.cancel();
    final socket = _socket;
    _socket = null;
    final subscription = _subscription;
    _subscription = null;
    // Before the waiting requests fail: whoever retries must not find the status still saying online.
    if (_current == LinkStatus.online) _set(LinkStatus.offline);
    for (final w in _waiting.values) {
      w.completeError(const NotOnlineException());
    }
    _waiting.clear();
    // Not awaited: closing a dead connection can take as long as the network wants.
    unawaited(subscription?.cancel() ?? Future<void>.value());
    unawaited(socket?.close() ?? Future<void>.value());
  }

  void _scheduleRetry() {
    if (!_running) return;
    _set(LinkStatus.offline);
    final wait = backoff[min(_attempt, backoff.length - 1)];
    _attempt++;
    _retry?.cancel();
    _retry = Timer(wait, () => unawaited(_open()));
  }

  void _set(LinkStatus s) {
    if (s == _current || _status.isClosed) return;
    _current = s;
    Logger.log(tag: LogTag.events, message: 'link ${s.name}');
    _status.add(s);
  }
}
