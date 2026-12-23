import 'package:flutter/material.dart';

import '../core/telecom/telecom_bridge.dart';
import '../l10n/l10n.dart';
import '../widgets/cos_dialog.dart';

bool _asked = false;

/// While One Dialer is the default phone app but incoming calls can't pop up, asks to allow it, once
/// per app start: Xiaomi's lock screen and pop-up window permissions first (with them the call screen
/// opens by itself), then full-screen notifications, which vivo and HyperOS leave off for a new
/// default phone app. Without them a call can ring with nothing on screen. Checked again when the app
/// comes back to the front, since a missed call may be what just showed it.
Future<void> askForFullScreen(BuildContext context) async {
  if (_asked) return;
  final health = await TelecomBridge.instance.getCallHealth();
  if (_asked || health['isDefaultDialer'] != true || !context.mounted) return;
  final l10n = context.l10n;
  final ask = switch (health) {
    {'xiaomiPopupsAllowed': false} => (l10n.xiaomiPopupsOff, l10n.xiaomiPopupsAsk, 'xiaomiPermissions'),
    {'fullScreenAllowed': false} => (l10n.fullScreenOff, l10n.fullScreenAsk, 'fullScreen'),
    _ => null,
  };
  if (ask == null) return;
  _asked = true;
  final (title, message, page) = ask;
  final allow = await showCosConfirm(
    context,
    title: title,
    message: message,
    cancelLabel: l10n.notNow,
    confirmLabel: l10n.allow,
  );
  if (allow) await TelecomBridge.instance.openSystemSettings(page);
}
