/// A code the keypad acts on as soon as it's typed, like AOSP's SpecialCharSequenceMgr.
sealed class SpecialCode {
  const SpecialCode();
}

/// `*#*#<digits>#*#*`: broadcast to whichever app registered it (testing menus and the like).
class SecretCode extends SpecialCode {
  const SecretCode(this.digits);
  final String digits;
}

/// `*#06#` (IMEI) or `*#07#` (SAR): the system or the phone maker's dialer code handles these.
class DeviceCode extends SpecialCode {
  const DeviceCode(this.code);
  final String code;
  bool get isImei => code == '*#06#';
}

/// `*#<digits>#`: a phone maker's code (ColorOS's `*#800#`) when an app registered it, otherwise a
/// network code (`*#21#`) that's dialled.
class ShortCode extends SpecialCode {
  const ShortCode(this.digits);
  final String digits;
}

final _secret = RegExp(r'^\*#\*#(\d+)#\*#\*$');
final _short = RegExp(r'^\*#(\d+)#$');

/// The special code [number] is, or null. `*123#` and plain numbers aren't: they're dialled.
SpecialCode? specialCode(String number) {
  if (_secret.firstMatch(number) case final m?) return SecretCode(m[1]!);
  if (number == '*#06#' || number == '*#07#') return DeviceCode(number);
  if (_short.firstMatch(number) case final m?) return ShortCode(m[1]!);
  return null;
}
