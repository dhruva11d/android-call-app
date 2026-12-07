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

  /// Lets the server pick the video layer from its bandwidth estimate.
  Future<void> selectAutomatic(MediaTicket ticket, String subscriptionId) => _client.send(
        'POST',
        '${ticket.sfuUrl}/simulcast-select',
        token: ticket.token,
        query: {'id': subscriptionId, 'layer': 'auto', 'policy': 'bwe'},
      );
}
