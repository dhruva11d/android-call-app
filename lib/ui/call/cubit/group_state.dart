part of 'group_cubit.dart';

sealed class GroupCall extends Equatable {
  const GroupCall();

  @override
  List<Object?> get props => [];
}

class GroupIdle extends GroupCall {
  const GroupIdle({this.errorCode});

  final String? errorCode;

  @override
  List<Object?> get props => [errorCode];
}

class GroupIncoming extends GroupCall {
  const GroupIncoming({required this.callId, required this.from, required this.others});

  final String callId;
  final String from;

  /// How many are in the call or rung, besides this phone.
  final int others;

  @override
  List<Object?> get props => [callId, from, others];
}

class GroupIn extends GroupCall {
  const GroupIn(this.callId, {this.snapshot, this.errorCode, this.someBusy = false});

  final String callId;
  final GroupSnapshot? snapshot;
  final String? errorCode;
  final bool someBusy;

  GroupIn copyWith({GroupSnapshot? snapshot, String? errorCode, bool? someBusy}) => GroupIn(
        callId,
        snapshot: snapshot ?? this.snapshot,
        errorCode: errorCode ?? this.errorCode,
        someBusy: someBusy ?? this.someBusy,
      );

  @override
  List<Object?> get props => [callId, snapshot, errorCode, someBusy];
}

class GroupOver extends GroupCall {
  const GroupOver(this.reason);

  final String? reason;

  @override
  List<Object?> get props => [reason];
}

/// What the host shares. [url] is null when the server does not know the web app's address.
class InviteLink extends Equatable {
  const InviteLink(this.link, {this.url});

  /// "CALLID.TOKEN": a key to the call, never logged.
  final String link;
  final String? url;

  String get shared => url ?? link;

  @override
  List<Object?> get props => [link, url];
}

class GroupState extends Equatable {
  const GroupState({
    this.enabled = false,
    this.call = const GroupIdle(),
    this.media = MediaStatus.off,
    this.muted = false,
    this.cameraOff = false,
    this.hasLocal = false,
    this.pictures = const {},
    this.dominant,
    this.active = const [],
    this.pinned,
    this.showAll = false,
    this.view = const Layout(),
    this.invite,
    this.limited = false,
  });

  /// The server offers group calls.
  final bool enabled;
  final GroupCall call;
  final MediaStatus media;
  final bool muted;
  final bool cameraOff;
  final bool hasLocal;

  /// Seats whose line has a picture.
  final Set<int> pictures;
  final String? dominant;
  final List<String> active;
  final String? pinned;
  final bool showAll;
  final Layout view;

  /// The join link, from when the host asks for it until they close it.
  final InviteLink? invite;

  /// This network blocks UDP, so the server sends small pictures over TCP.
  final bool limited;

  /// Ringing or talking, as far as this phone is concerned.
  bool get busy => call is GroupIncoming || call is GroupIn;

  bool speaking(String userId) => userId == dominant || active.contains(userId);

  GroupState copyWith({
    bool? enabled,
    GroupCall? call,
    MediaStatus? media,
    bool? muted,
    bool? cameraOff,
    bool? hasLocal,
    Set<int>? pictures,
    String? Function()? dominant,
    List<String>? active,
    String? Function()? pinned,
    bool? showAll,
    Layout? view,
    InviteLink? Function()? invite,
    bool? limited,
  }) =>
      GroupState(
        enabled: enabled ?? this.enabled,
        call: call ?? this.call,
        media: media ?? this.media,
        muted: muted ?? this.muted,
        cameraOff: cameraOff ?? this.cameraOff,
        hasLocal: hasLocal ?? this.hasLocal,
        pictures: pictures ?? this.pictures,
        dominant: dominant != null ? dominant() : this.dominant,
        active: active ?? this.active,
        pinned: pinned != null ? pinned() : this.pinned,
        showAll: showAll ?? this.showAll,
        view: view ?? this.view,
        invite: invite != null ? invite() : this.invite,
        limited: limited ?? this.limited,
      );

  @override
  List<Object?> get props =>
      [enabled, call, media, muted, cameraOff, hasLocal, pictures, dominant, active, pinned, showAll, view, invite, limited];
}
