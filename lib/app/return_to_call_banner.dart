import '../core/telecom/call_info.dart';

const _reachable = {CallState.ringing, CallState.active, CallState.holding, CallState.dialing, CallState.connecting};

/// The call the nav bar's return-to-call button opens; null while there's none. A ringing one comes
/// first (the phone may have hidden its banner, and then this is the way to it), then the active one.
CallInfo? ongoingCall(CallSnapshot? snapshot) {
  final calls = (snapshot?.calls ?? const <CallInfo>[]).where((c) => _reachable.contains(c.state));
  return calls.where((c) => c.state == CallState.ringing).firstOrNull ??
      calls.where((c) => c.state == CallState.active).firstOrNull ??
      calls.firstOrNull;
}
