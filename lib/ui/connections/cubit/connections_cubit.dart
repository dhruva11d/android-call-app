import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../core/data_models/connection/connection.dart';
import '../../../core/data_models/error/app_exceptions.dart';
import '../../../core/repository/repository.dart';

part 'connections_state.dart';

class ConnectionsCubit extends Cubit<ConnectionsState> {
  ConnectionsCubit(this.repository) : super(const ConnectionsState());

  final AppRepository repository;

  Future<void> load() => _run(() async {
        final people = await repository.connections();
        emit(state.copyWith(loading: false, people: people));
      });

  Future<void> createInvite() => _run(() async {
        final code = await repository.createInvite();
        emit(state.copyWith(loading: false, inviteCode: code));
      });

  Future<void> redeem(String code) => _run(() async {
        final result = await repository.redeem(code);
        final people = await repository.connections();
        emit(state.copyWith(loading: false, people: people, connected: result));
      });

  Future<void> remove(Connection person) => _run(() async {
        await repository.removeConnection(person.id);
        emit(state.copyWith(loading: false, people: await repository.connections()));
      });

  /// Called on sign-out: the next person must not see this one's list.
  void reset() => emit(const ConnectionsState());

  Future<void> _run(Future<void> Function() action) async {
    emit(state.copyWith(loading: true));
    try {
      await action();
    } on ApiException catch (e) {
      emit(state.copyWith(loading: false, errorCode: errorCodeOf(e)));
    } on NetworkException catch (e) {
      emit(state.copyWith(loading: false, errorCode: errorCodeOf(e)));
    } on SignedOutException {
      // AuthCubit takes the app to the sign-in screen.
      emit(state.copyWith(loading: false));
    }
  }
}
