import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:call_app/core/data_models/auth/session.dart';
import 'package:call_app/core/datasource/local/local_datasource.dart';
import 'package:call_app/core/datasource/remote/remote_datasource_implementation.dart';
import 'package:call_app/core/http_client/dio_client.dart';
import 'package:call_app/core/managers/session/session_manager.dart';
import 'package:call_app/core/repository/repository_implementation.dart';
import 'package:dio/dio.dart';

class Reply {
  const Reply(this.status, [this.body, this.headers = const {}]);

  final int status;
  final Object? body;
  final Map<String, String> headers;
}

/// Stands where the network would be. [calls] records "METHOD path"; [requests] keeps everything.
class FakeHttp implements HttpClientAdapter {
  FakeHttp(this.handler);

  FutureOr<Reply> Function(RequestOptions request) handler;
  final requests = <RequestOptions>[];

  List<String> get calls => [for (final r in requests) '${r.method} ${r.uri.path}'];

  DioClient get client => DioClient(baseUrl: 'http://x', adapter: this);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    requests.add(options);
    final reply = await handler(options);
    return ResponseBody.fromString(
      reply.body == null ? '' : jsonEncode(reply.body),
      reply.status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        for (final h in reply.headers.entries) h.key: [h.value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class MemoryLocalDatasource implements LocalDatasource {
  Session? saved;

  @override
  Future<Session?> loadSession() async => saved;

  @override
  Future<void> saveSession(Session session) async => saved = session;

  @override
  Future<void> clearSession() async => saved = null;
}

/// The real repository, session manager and datasource on top of [http].
RepositoryImpl repositoryOn(FakeHttp http, {LocalDatasource? local, DateTime Function()? now}) {
  final remote = RemoteDatasourceImpl(client: http.client);
  return RepositoryImpl(
    remoteDatasource: remote,
    sessionManager: SessionManager(remote, local ?? MemoryLocalDatasource(), now: now),
  );
}

Map<String, dynamic> sessionJson({String access = 'a1', String refresh = 'r1', DateTime? expires}) => {
      'access_token': access,
      'access_expires_at': (expires ?? DateTime.utc(2100)).toUtc().toIso8601String(),
      'refresh_token': refresh,
      'user': {'id': 'u1', 'username': 'ravi', 'display_name': 'Ravi'},
    };
