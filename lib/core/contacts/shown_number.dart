import 'dart:ui';

import '../../l10n/l10n.dart';
import '../prefs/dialer_prefs.dart';
import '../telecom/telecom_bridge.dart';
import 'contacts_repository.dart';

/// Numbers as `NumberDisplay.kt` spaced them, by the number as it came.
final _spaced = <String, String>{};

/// [number] as every screen shows it: the form its contact was saved in, else the form it came in,
/// spaced its own country's way ([spaced], when the caller has it). Only for the eye: call, copy,
/// match and block with [number] itself. Cheap enough for a list row: nothing is asked of Android.
String shownNumber(String number, [String? spaced]) =>
    ltrNumber(ContactsRepository.instance.contactFor(number)?.shownFor(number) ?? spaced ?? _spaced[number] ?? number);

/// Holds an already spaced number together in Arabic, which would otherwise show its groups in
/// reverse order after Arabic words and on right-to-left pages.
String ltrNumber(String shown) =>
    (appLocale(DialerPrefs.instance.language.value) ?? PlatformDispatcher.instance.locale).languageCode == 'ar' &&
        shown.isNotEmpty
    ? '\u2066$shown\u2069'
    : shown;

/// Keeps the spacing the call log's rows came with, for the places that only have the number.
void rememberSpacing(String number, String? spaced) {
  if (spaced != null) _spaced[number] = spaced;
}

/// Spaces [numbers] that come from neither the contacts nor the call log (the block list, the
/// vault, recordings, a SIM card), all in one request, so [shownNumber] has them.
Future<void> spaceNumbers(Iterable<String> numbers) async {
  final ask = {...numbers}.toList();
  if (ask.isEmpty) return;
  try {
    final described = await TelecomBridge.instance.describeNumbers(ask);
    for (final (i, d) in described.indexed) {
      rememberSpacing(ask[i], d.formatted);
    }
  } on Object {
    // They show as they came.
  }
}
