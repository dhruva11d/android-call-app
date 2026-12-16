import '../../data_models/call/group_call.dart';
import '../../data_models/call/media_ticket.dart';
import '../../http_client/dio_client.dart';

class Subscription {
  const Subscription({required this.id, required this.answerSdp});

  final String id;
  final String answerSdp;
}

/// The media server's HTTP signalling. The ticket's token goes in the header, never in the URL.
class SfuClient {
  SfuClient(this._client);

  final DioClient _client;

  Future<String> publish(MediaTicket ticket, String offerSdp) async {
    final response = await _client.send(
      'POST',
      '${ticket.sfuUrl}/simulcast',
      token: ticket.token,
      query: {'room': ticket.room, 'user': ticket.publishAs},
      body: {'type': 'offer', 'sdp': offerSdp},
    );
    return (response.data as Map<String, dynamic>)['sdp'] as String;
  }

  /// Who is sending video in this room right now.
  Future<List<String>> publishers(MediaTicket ticket) async {
    final response = await _client.send(
      'GET',
      '${ticket.sfuUrl}/simulcast-room',
      token: ticket.token,
      query: {'room': ticket.room},
    );
    return [for (final p in (response.data as Map<String, dynamic>)['publishers'] as List<dynamic>) p as String];
  }

  Future<Subscription> subscribe(MediaTicket ticket, String from, String offerSdp) async {
    final response = await _client.send(
      'POST',
      '${ticket.sfuUrl}/simulcast-sub',
      token: ticket.token,
      query: {'room': ticket.room, 'from': from},
      body: {'type': 'offer', 'sdp': offerSdp},
    );
    return Subscription(
      id: response.headers.value('x-sub-id') ?? '',
      answerSdp: (response.data as Map<String, dynamic>)['sdp'] as String,
    );
  }

  /// One connection that carries everybody else of a group call.
  Future<Subscription> openDownlink(GroupTicket ticket, String offerSdp) async {
    final response = await _client.send(
      'POST',
      '${ticket.sfuUrl}/simulcast-down',
      token: ticket.token,
      query: {'room': ticket.room, 'user': ticket.publishAs},
      body: {'type': 'offer', 'sdp': offerSdp},
    );
    return Subscription(
      id: response.headers.value('x-sub-id') ?? '',
      answerSdp: (response.data as Map<String, dynamic>)['sdp'] as String,
    );
  }

  /// Which seats are on screen and how big. The list replaces the last one.
  Future<void> want(GroupTicket ticket, String downlinkId, List<Want> want) => _client.send(
        'POST',
        '${ticket.sfuUrl}/simulcast-want',
        token: ticket.token,
        body: {'sub': downlinkId, 'want': [for (final w in want) w.toJson()]},
      );

  /// Lets the server pick the video layer from its bandwidth estimate.
  Future<void> selectAutomatic(MediaTicket ticket, String subscriptionId) => _client.send(
        'POST',
        '${ticket.sfuUrl}/simulcast-select',
        token: ticket.token,
        query: {'id': subscriptionId, 'layer': 'auto', 'policy': 'bwe'},
      );
}
