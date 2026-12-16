import '../../core/const/constants.dart';
import 'languages.dart';

class LanguageEn extends Languages {
  @override
  String get appName => Constants.appName;

  @override
  String get signIn => 'Sign in';

  @override
  String get createAccount => 'Create account';

  @override
  String get username => 'Username';

  @override
  String get displayName => 'Your name';

  @override
  String get password => 'Password';

  @override
  String get logout => 'Sign out';

  @override
  String get people => 'People';

  @override
  String get noPeopleYet => 'No one yet. Create an invite code, or enter one you were given.';

  @override
  String get createInvite => 'Create invite';

  @override
  String get enterInvite => 'Enter code';

  @override
  String get inviteCode => 'Invite code';

  @override
  String get inviteCodeHint => 'Send this to one person. It works once and is shown only now.';

  @override
  String get copy => 'Copy';

  @override
  String get copied => 'Copied.';

  @override
  String get connect => 'Connect';

  @override
  String get cancel => 'Cancel';

  @override
  String get remove => 'Remove';

  @override
  String get call => 'Call';

  @override
  String get accept => 'Accept';

  @override
  String get decline => 'Decline';

  @override
  String get hangUp => 'Hang up';

  @override
  String get close => 'Close';

  @override
  String get mute => 'Mute';

  @override
  String get unmute => 'Unmute';

  @override
  String get cameraOn => 'Camera on';

  @override
  String get cameraOff => 'Camera off';

  @override
  String get switchCamera => 'Flip';

  @override
  String get calling => 'Calling…';

  @override
  String get ringing => 'Ringing…';

  @override
  String get incomingCall => 'Incoming call';

  @override
  String get incomingCallsChannel => 'Incoming calls';

  @override
  String get incomingCallsChannelDescription => 'Rings when someone calls you while the app is closed.';

  @override
  String get missedCall => 'Missed call';

  @override
  String get missedCallsChannel => 'Missed calls';

  @override
  String get fullScreenBlocked => 'Calls cannot open full screen on this phone.';

  @override
  String get allow => 'Allow';

  @override
  String get callInProgress => 'Call in progress';

  @override
  String get connecting => 'Connecting…';

  @override
  String get reconnecting => 'Reconnecting…';

  @override
  String get inCall => 'In call';

  @override
  String get peerMuted => 'Their microphone is off';

  @override
  String get peerCameraOff => 'Their camera is off';

  @override
  String get mediaDenied => 'Allow the camera and microphone in Android settings.';

  @override
  String get offline => 'Not connected to the server. Calls cannot reach you.';

  @override
  String get replaced => 'This account is now in use on another phone.';

  @override
  String get useHere => 'Use here';

  @override
  String get required => 'Fill this in.';

  @override
  String get invalidUsername => 'Username must be 3 to 24 letters, digits or _.';

  @override
  String get invalidPassword => 'Password must be 10 to 128 characters and not a common one.';

  @override
  String get invalidDisplayName => 'Name must be 1 to 50 characters.';

  @override
  String serverAddress(String url) => 'Server: $url';

  @override
  String nowConnected(String name) => 'You are now connected to $name.';

  @override
  String alreadyConnected(String name) => 'You were already connected to $name.';

  @override
  String get back => 'Back';

  @override
  String get tryAgain => 'Try again';

  @override
  String get newGroupCall => 'New group call';

  @override
  String get groupCall => 'Group call';

  @override
  String get addPerson => 'Add person';

  @override
  String get add => 'Add';

  @override
  String get leave => 'Leave';

  @override
  String get allPeople => 'All people';

  @override
  String get everybodyHere => 'Everybody you know is already here.';

  @override
  String get waitingForOthers => 'Waiting for the others…';

  @override
  String get someAreBusy => 'Some people are in another call and were not rung.';

  @override
  String get mutedTag => 'muted';

  @override
  String get pinnedTag => 'pinned';

  @override
  String get hostTag => 'host';

  @override
  String get inviteLink => 'Invite link';

  @override
  String get inviteLinkHint => 'Anyone signed in who has it can join. Share it with care.';

  @override
  String get newLink => 'New link';

  @override
  String get turnOff => 'Turn off';

  @override
  String get endForAll => 'End for all';

  @override
  String get endForAllQuestion => 'End the call for everyone?';

  @override
  String get removeFromCall => 'Remove from call';

  @override
  String get joinWithLink => 'Join with link';

  @override
  String get pasteLink => 'Paste a call link';

  @override
  String get join => 'Join';

  @override
  String get pinTile => 'Pin or unpin';

  @override
  String get limitedNetwork => 'Limited network: pictures are smaller.';

  @override
  String get securing => 'Securing…';

  @override
  String get endToEndEncrypted => '🔒 End-to-end encrypted';

  @override
  String securityKeyChanged(String names) => 'Security key changed: $names. Compare the security code.';

  @override
  String cannotDecryptFrom(String names) => "Can't decrypt: $names";

  @override
  String get cantDecrypt => "Can't decrypt";

  @override
  String get securityCode => 'Security code';

  @override
  String get securityCodeHint => 'The same numbers on every screen mean nobody swapped a key. Read them out to compare.';

  @override
  String get continueCall => 'Continue';

  @override
  String get notVerifiedTag => 'not verified';

  @override
  String groupCallOf(int people) => 'Group call · $people people';

  @override
  String groupIncoming(int others) =>
      others > 0 ? 'is calling you: group call with $others more' : 'is calling you: group call';

  @override
  String ringingNames(String names) => 'Ringing: $names';

  @override
  String isSpeaking(String name) => '$name is speaking';

  @override
  String errorMessage(String code) => switch (code) {
        'offline' => 'Cannot reach the server. Check the connection.',
        'signed_out' => 'You were signed out. Sign in again.',
        'username_taken' => 'That username is taken.',
        'invalid_username' => invalidUsername,
        'invalid_display_name' => invalidDisplayName,
        'weak_password' => invalidPassword,
        'bad_credentials' => 'Wrong username or password.',
        'rate_limited' => 'Too many tries. Wait a minute.',
        'invalid_code' => 'That invite code does not work. Ask for a new one.',
        'own_code' => 'That is your own invite code.',
        'not_connected' => 'You are not connected to that person.',
        'caller_busy' => 'You are already in a call.',
        'not_found' => 'That no longer exists.',
        'in_call' => 'End the call first.',
        'call_full' => 'The call is full (10 people).',
        'too_many_invitees' => 'A call holds 10 people.',
        'server_busy' => 'The server is busy. Try again later.',
        'unavailable' => 'Group calls are not available.',
        'update_required' => 'Someone you chose needs to update the app first.',
        'wrong_kind' => 'That does not work on this call.',
        'bad_request' => 'Choose at least two people.',
        'not_host' => 'Only the host can do that.',
        'link_invalid' => 'This link no longer works.',
        'removed' => 'The host removed you from this call.',
        'e2ee_required' => 'This call is end-to-end encrypted. It needs an up-to-date app or browser.',
        'key_unavailable' => 'Could not get the encryption key yet.',
        _ => 'Something went wrong.',
      };

  @override
  String endReason(String? reason) => switch (reason) {
        'busy' => 'They are in another call.',
        'missed' => 'No answer.',
        'declined' => 'Call declined.',
        'cancelled' => 'Call cancelled.',
        'completed' => 'Call ended.',
        'failed' => 'Could not connect the call.',
        'dropped' => 'The connection was lost.',
        'host_ended' => 'The host ended the call.',
        'removed' => 'The host removed you from the call.',
        _ => 'Call ended.',
      };
}
