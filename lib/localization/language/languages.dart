import 'package:flutter/widgets.dart';

abstract class Languages {
  static Languages of(BuildContext context) => Localizations.of<Languages>(context, Languages)!;

  String get appName;

  String get signIn;

  String get createAccount;

  String get username;

  String get displayName;

  String get password;

  String get logout;

  String get people;

  String get noPeopleYet;

  String get createInvite;

  String get enterInvite;

  String get inviteCode;

  String get inviteCodeHint;

  String get copy;

  String get copied;

  String get connect;

  String get cancel;

  String get remove;

  String get call;

  String get accept;

  String get decline;

  String get hangUp;

  String get close;

  String get mute;

  String get unmute;

  String get cameraOn;

  String get cameraOff;

  String get switchCamera;

  String get calling;

  String get ringing;

  String get incomingCall;

  String get incomingCallsChannel;

  String get incomingCallsChannelDescription;

  String get missedCall;

  String get missedCallsChannel;

  String get fullScreenBlocked;

  String get allow;

  String get callInProgress;

  String get connecting;

  String get reconnecting;

  String get inCall;

  String get peerMuted;

  String get peerCameraOff;

  String get mediaDenied;

  String get offline;

  String get replaced;

  String get useHere;

  String get required;

  String get invalidUsername;

  String get invalidPassword;

  String get invalidDisplayName;

  String serverAddress(String url);

  String nowConnected(String name);

  String alreadyConnected(String name);

  String get back;

  String get tryAgain;

  String get newGroupCall;

  String get groupCall;

  String get addPerson;

  String get add;

  String get leave;

  String get allPeople;

  String get everybodyHere;

  String get waitingForOthers;

  String get someAreBusy;

  String get mutedTag;

  String get pinnedTag;

  String get hostTag;

  String get inviteLink;

  String get inviteLinkHint;

  String get newLink;

  String get turnOff;

  String get endForAll;

  String get endForAllQuestion;

  String get removeFromCall;

  String get joinWithLink;

  String get pasteLink;

  String get join;

  String get pinTile;

  String get limitedNetwork;

  String get securing;

  String get endToEndEncrypted;

  String securityKeyChanged(String names);

  String cannotDecryptFrom(String names);

  String get cantDecrypt;

  String get securityCode;

  String get securityCodeHint;

  String get continueCall;

  String get notVerifiedTag;

  String groupCallOf(int people);

  String groupIncoming(int others);

  String ringingNames(String names);

  String isSpeaking(String name);

  /// Text for an error code of PROTOCOL.md, plus the app's own `offline` and `signed_out`.
  String errorMessage(String code);

  /// Text for a call's `end_reason`.
  String endReason(String? reason);
}
