import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';

import '../../../core/data_models/call/media_ticket.dart';
import '../../../core/logger/logger.dart';
import '../../../core/managers/media/media_engine.dart';
import '../../../core/managers/media/media_session.dart';
import '../../../core/managers/media/sfu_client.dart';

part 'media_state.dart';

class MediaCubit extends Cubit<MediaState> implements MediaSession {
  MediaCubit({
    required this.sfu,
    required this.createEngine,
    this.peerPoll = const Duration(milliseconds: 500),
    this.peerWait = const Duration(seconds: 20),
    this.retryAfter = const Duration(seconds: 2),
  }) : super(const MediaState());

  final SfuClient sfu;
  final MediaEngine Function(bool encrypted) createEngine;
  final Duration peerPoll;
  final Duration peerWait;
  final Duration retryAfter;

  /// Asks the server for a new ticket: the old one may have expired. Set once at start-up.
  void Function()? onNeedTicket;

  MediaEngine? _engine;
  String? _room;
  bool _encrypted = false;
  Timer? _retry;

  /// Bumped by every join and leave, so that work for an abandoned join stops after its next await.
  int _generation = 0;

  Widget? get localView => state.hasLocal ? _engine?.localView() : null;

  Widget? get remoteView => state.hasRemote ? _engine?.remoteView() : null;

  @override
  Future<void> join(MediaTicket ticket, {bool encrypted = false}) async {
    final healthy = state.status == MediaStatus.joining || state.status == MediaStatus.joined;
    if (_room == ticket.room && _encrypted == encrypted && healthy) return;
    final generation = ++_generation;
    _retry?.cancel();
    await _closeEngine();
    if (generation != _generation) return;
    _room = ticket.room;
    _encrypted = encrypted;
    final engine = _engine = createEngine(encrypted);
    engine.onFailed = () => _failed(generation);
    engine.onRemoteMedia = () {
      if (generation == _generation) emit(state.copyWith(hasRemote: true));
    };
    emit(state.copyWith(status: MediaStatus.joining, hasLocal: false, hasRemote: false));
    try {
      await engine.openLocalMedia(muted: state.muted, cameraOff: state.cameraOff);
      if (generation != _generation) return;
      emit(state.copyWith(hasLocal: true));

      final offer = await engine.createPublishOffer();
      if (generation != _generation) return;
      final answer = await sfu.publish(ticket, offer);
      if (generation != _generation) return;
      await engine.setPublishAnswer(answer);
      if (generation != _generation) return;
      emit(state.copyWith(status: MediaStatus.joined));

      // Subscribing before the other person sends would fix the wrong video codec for this connection.
      final peer = ticket.watch.first;
      await _waitFor(ticket, peer, generation);
      if (generation != _generation) return;
      final subscribeOffer = await engine.createSubscribeOffer();
      if (generation != _generation) return;
      final subscription = await sfu.subscribe(ticket, peer, subscribeOffer);
      if (generation != _generation) return;
      await engine.setSubscribeAnswer(subscription.answerSdp);
      if (generation != _generation) return;
      await sfu.selectAutomatic(ticket, subscription.id);
    } on MediaPermissionException {
      if (generation != _generation) return;
      await _closeEngine();
      emit(state.copyWith(status: MediaStatus.denied, hasLocal: false));
    } catch (e) {
      // Anything from the network or the WebRTC library: all are answered the same way, by joining again.
      Logger.log(tag: LogTag.media, message: 'join failed: $e');
      _failed(generation);
    }
  }

  Future<void> _waitFor(MediaTicket ticket, String peer, int generation) async {
    final deadline = DateTime.now().add(peerWait);
    while (generation == _generation) {
      if ((await sfu.publishers(ticket)).contains(peer)) return;
      if (DateTime.now().isAfter(deadline)) throw TimeoutException('the other side sent no video');
      await Future<void>.delayed(peerPoll);
    }
  }

  void _failed(int generation) {
    if (generation != _generation) return;
    _generation++; // the rest of the failed join must not carry on and report success
    emit(state.copyWith(status: MediaStatus.retrying));
    _retry?.cancel();
    _retry = Timer(retryAfter, () => onNeedTicket?.call());
  }

  void toggleMute() {
    final muted = !state.muted;
    _engine?.setMuted(muted);
    emit(state.copyWith(muted: muted));
  }

  void toggleCamera() {
    final cameraOff = !state.cameraOff;
    _engine?.setCameraEnabled(!cameraOff);
    emit(state.copyWith(cameraOff: cameraOff));
  }

  Future<void> switchCamera() async => _engine?.switchCamera();

  Future<List<String>> stats() async {
    try {
      return await _engine?.stats() ?? const [];
    } catch (e) {
      // The connection can close between asking and answering.
      Logger.log(tag: LogTag.media, message: 'no statistics: ${e.runtimeType}');
      return const [];
    }
  }

  @override
  Future<void> leave() async {
    _generation++;
    _retry?.cancel();
    _room = null;
    // The views go away before the renderers behind them are disposed.
    emit(const MediaState());
    await _closeEngine();
  }

  Future<void> _closeEngine() async {
    final engine = _engine;
    _engine = null;
    await engine?.close();
  }

  @override
  Future<void> close() async {
    _generation++;
    _retry?.cancel();
    await _closeEngine();
    return super.close();
  }
}
