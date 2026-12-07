import 'dart:async';

import 'package:bloc/bloc.dart';

import '../../../core/events/events_client.dart';

/// Whether calls can reach this phone right now.
class LinkCubit extends Cubit<LinkStatus> {
  LinkCubit(this.events) : super(events.currentStatus) {
    _subscription = events.status.listen(emit);
  }

  final EventsClient events;
  late final StreamSubscription<LinkStatus> _subscription;

  void connect() => events.start();

  Future<void> disconnect() => events.stop();

  @override
  Future<void> close() async {
    await _subscription.cancel();
    return super.close();
  }
}
