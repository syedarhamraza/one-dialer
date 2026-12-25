import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/contacts/contacts_repository.dart';
import '../../core/crash_reporting.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../../core/telecom/call_info.dart';
import '../../core/telecom/telecom_bridge.dart';
import '../../widgets/letter_avatar.dart';
import '../photo_crop/crop_math.dart';
import 'call_gradients.dart';
import 'call_pictures.dart';

enum BackgroundKind { gradient, contactPhoto, photo }

/// A chosen call background, for one contact or for all calls.
@immutable
class CallBackground {
  /// Aurora in the caller's own colours is what shows until something is chosen.
  const CallBackground.gradient([this.pattern = GradientPattern.aurora, this.colour = auto])
    : kind = BackgroundKind.gradient,
      file = null,
      blur = 0,
      style = PhotoStyle.original,
      tint = ButtonTint.main,
      framing = null;

  /// Whoever calls: their contact photo.
  const CallBackground.contactPhoto({this.blur = 0, this.style = PhotoStyle.original, this.tint = ButtonTint.main})
    : kind = BackgroundKind.contactPhoto,
      pattern = GradientPattern.aurora,
      colour = auto,
      file = null,
      framing = null;

  /// The picked photo [file], in the backgrounds folder.
  const CallBackground.photo(
    String this.file, {
    this.blur = 0,
    this.style = PhotoStyle.original,
    this.tint = ButtonTint.main,
    this.framing,
  }) : kind = BackgroundKind.photo,
       pattern = GradientPattern.aurora,
       colour = auto;

  static const auto = 'auto';

  /// What Blur & dim became: the step nearest to how it looked.
  static const _oldBlur = 4;

  final BackgroundKind kind;
  final GradientPattern pattern;

  /// [auto] (the caller's own), a [CallPalette.named] name, or `#rrggbb` for a colour picked before
  /// those existed.
  final String colour;
  final String? file;

  /// 0 (sharp) to 5, for photos.
  final int blur;
  final PhotoStyle style;
  final ButtonTint tint;

  /// Where [file] was cut from the original, so Resize opens as it was left.
  final CropFraming? framing;

  CallBackground copyWith({GradientPattern? pattern, String? colour, int? blur, PhotoStyle? style, ButtonTint? tint}) =>
      switch (kind) {
        BackgroundKind.gradient => CallBackground.gradient(pattern ?? this.pattern, colour ?? this.colour),
        BackgroundKind.contactPhoto => CallBackground.contactPhoto(
          blur: blur ?? this.blur,
          style: style ?? this.style,
          tint: tint ?? this.tint,
        ),
        BackgroundKind.photo => CallBackground.photo(
          file!,
          blur: blur ?? this.blur,
          style: style ?? this.style,
          tint: tint ?? this.tint,
          framing: framing,
        ),
      };

  /// As it's saved: `gradient:<pattern>,<colour>`, `contact:<blur>,<style>` or
  /// `photo:<file>,<blur>,<style>[,<framing>]`, a photo's with `,<tint>` last unless it's the main one.
  String get stored => switch (kind) {
    BackgroundKind.gradient => 'gradient:${pattern.name},$colour',
    BackgroundKind.contactPhoto => 'contact:$blur,${style.name}$_storedTint',
    BackgroundKind.photo =>
      'photo:$file,$blur,${style.name}${framing == null ? '' : ',${framing!.stored}'}$_storedTint',
  };

  String get _storedTint => tint == ButtonTint.main ? '' : ',${tint.name}';

  /// A saved value; null for none or anything unreadable. Values from before the gradients still
  /// show what was picked: `color:<argb hex>` (Aurora in that hue), `auto:`, `photo:<file>` and
  /// `contact:`, and with Blur & dim `soft:<file>` and `contact:soft`.
  static CallBackground? parse(String? value) {
    final split = value?.indexOf(':') ?? -1;
    if (split < 0) return null;
    final (kind, data) = (value!.substring(0, split), value.substring(split + 1));
    final parts = data.split(',');
    String? part(int i) => i < parts.length ? parts[i] : null;
    int blur(int i) => (int.tryParse(part(i) ?? '') ?? 0).clamp(0, CallPhoto.sigma.length - 1);
    PhotoStyle style(int i) => PhotoStyle.values.asNameMap()[part(i)] ?? PhotoStyle.original;
    final tint = ButtonTint.values.asNameMap()[parts.last] ?? ButtonTint.main;
    switch (kind) {
      case 'gradient':
        final colour = part(1) ?? auto;
        return CallBackground.gradient(
          GradientPattern.values.asNameMap()[part(0)] ?? GradientPattern.aurora,
          CallPalette.named.containsKey(colour) || _hex(colour) != null ? colour : auto,
        );
      case 'auto':
        return const CallBackground.gradient();
      case 'color':
        final argb = int.tryParse(data, radix: 16);
        if (argb == null) return null;
        return CallBackground.gradient(
          GradientPattern.aurora,
          '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
        );
      case 'contact':
        return data == 'soft'
            ? const CallBackground.contactPhoto(blur: _oldBlur)
            : CallBackground.contactPhoto(blur: blur(0), style: style(1), tint: tint);
      case 'photo' || 'soft':
        final file = parts.first;
        // A bare file name only: the value must never point outside the backgrounds folder.
        if (file.isEmpty || file.contains('/') || file.contains('..')) return null;
        return CallBackground.photo(
          file,
          blur: kind == 'soft' ? _oldBlur : blur(1),
          style: style(2),
          tint: tint,
          framing: CropFraming.parse(parts.skip(3).take(4)),
        );
    }
    return null;
  }

  static Color? _hex(String colour) {
    if (!colour.startsWith('#') || colour.length != 7) return null;
    final rgb = int.tryParse(colour.substring(1), radix: 16);
    return rgb == null ? null : Color(0xFF000000 | rgb);
  }

  /// The gradient itself for a caller whose own colours are [callers] (their photo's, or their
  /// avatar's).
  CallGradient gradient(List<Color> callers) => CallPalette.named.containsKey(colour)
      ? CallGradient.named(pattern, colour)
      : CallGradient.from(pattern, _hex(colour) == null ? callers : [_hex(colour)!]);

  @override
  bool operator ==(Object other) => other is CallBackground && other.stored == stored;

  @override
  int get hashCode => stored.hashCode;
}

/// The colour a caller without a photo is known by; [seed] is their name, null for private,
/// conference and unknown calls.
Color callerColour(String? seed) => seed == null ? const Color(0xFF297AA3) : LetterAvatar.colorFor(seed);

/// One rule for what a call shows: the contact's [own] choice, else the one for [all] calls, else
/// Aurora in the caller's own colours, which also stands in for a photo that isn't there.
CallLook callLook({
  CallBackground? own,
  CallBackground? all,
  ImageProvider? callerPhoto,
  List<Color>? tones,
  String? seed,
  ImageProvider Function(String file)? open,
}) {
  final pick = own ?? all ?? const CallBackground.gradient();
  return CallLook(
    pick.gradient(tones ?? [callerColour(seed)]),
    photo: switch (pick.kind) {
      BackgroundKind.gradient => null,
      BackgroundKind.contactPhoto => callerPhoto,
      BackgroundKind.photo => open?.call(pick.file!),
    },
    blur: pick.blur,
    style: pick.style,
    tint: pick.tint,
  );
}

/// A photo framed in Move and scale, not saved yet.
@immutable
class FramedPhoto {
  const FramedPhoto(this.jpeg, this.framing, {this.original});

  /// The framed part.
  final Uint8List jpeg;
  final CropFraming? framing;

  /// The whole photo when it was just picked; null when a saved one was only framed again.
  final Uint8List? original;
}

/// The saved call backgrounds, per contact id or `all`. The call screen's engine keeps what the
/// calls on screen need, read afresh for each new call so a change made in the app shows on the next.
class CallBackgrounds extends ChangeNotifier {
  CallBackgrounds._();

  static final instance = CallBackgrounds._();

  /// How long a ringing call waits for its background: past this it shows Aurora in the caller's
  /// own colours, and the background fades in when it comes.
  static const patience = Duration(milliseconds: 300);

  final _stored = <String, CallBackground?>{};

  /// Each scope's picked photo, kept while another background is in use.
  final _kept = <String, CallBackground?>{};

  /// Each contact's own answer buttons.
  final _buttons = <String, String?>{};

  /// The own answer buttons of each call's contact, from before the call was ready: they can't
  /// change under a finger.
  final _answers = <String, String>{};
  final _photos = <String, Uint8List?>{};
  final _tones = <String, List<Color>?>{};
  final _loads = <Object, Future<void>>{};

  /// Calls whose background is ready, or that have waited long enough.
  final _ready = <String>{};
  final _asked = <String>{};
  int _round = 0;
  String? _dir;

  @visibleForTesting
  void useFolder(String dir) => _dir = dir;

  Future<String> _folder() async => _dir ??= '${(await getApplicationSupportDirectory()).path}/call_bg';

  /// The whole photos behind the picked ones, for zooming back out. Apart from them: too big for
  /// Android's cloud backup, which leaves this folder out.
  Future<String> _originals() async => '${await _folder()}_full';

  /// The saved background for [scope], once [load]ed.
  CallBackground? stored(String scope) => _stored[scope];

  /// [scope]'s picked photo, in use or not, once [load]ed.
  CallBackground? kept(String scope) => _kept[scope];

  /// [contactId]'s own answer buttons, once [load]ed; null for the same as all calls.
  String? buttons(String contactId) => _buttons[contactId];

  /// The answer buttons a call shows: its contact's own, else the ones for all calls.
  String answerStyle(String callId) => _answers[callId] ?? DialerPrefs.instance.answerStyle.value;

  /// The contact's full photo, once [loadPhoto]ed.
  Uint8List? photo(String contactId) => _photos[contactId];

  /// The photo's main colours, once [loadTones]ed (null: no photo).
  List<Color>? tones(String contactId) => _tones[contactId];

  ImageProvider open(String file) => FileImage(File('${_dir ?? ''}/$file'));

  /// What the call screen shows for a call from [contactId] (null: not a contact) with [seed]'s colour.
  CallLook lookFor(String? contactId, String? seed) => callLook(
    own: contactId == null ? null : _stored[contactId],
    all: _stored['all'],
    callerPhoto: switch (contactId == null ? null : _photos[contactId]) {
      final photo? => MemoryImage(photo),
      null => null,
    },
    tones: contactId == null ? null : _tones[contactId],
    seed: seed,
    open: open,
  );

  /// Whether the caller's own photo fills the screen (the header then drops its small one).
  bool callerPhotoFills(String contactId) {
    final pick = _stored[contactId] ?? _stored['all'];
    // Blurred, the small photo stays in the header: the backdrop no longer shows the face.
    return pick?.kind == BackgroundKind.contactPhoto && pick!.blur == 0 && _photos[contactId] != null;
  }

  // --- A call ------------------------------------------------------------------

  bool ready(String callId) => _ready.contains(callId);

  /// Gets what [call] shows ready before it's drawn, once per call. Never throws.
  void prepare(CallInfo call, String? seed) {
    if (!_asked.add(call.id)) return;
    final round = _round;
    _prepare(call, seed)
        .timeout(patience, onTimeout: () => reportStep('background_late'))
        .catchError((Object error, StackTrace stack) => reportFailure('call_bg_load', error, stack))
        .whenComplete(() {
          if (round != _round) return;
          _ready.add(call.id);
          notifyListeners();
        });
  }

  Future<void> _prepare(CallInfo call, String? seed) async {
    final all = load('all');
    String? id;
    if (!call.isPrivate && !call.isConference) {
      final repo = ContactsRepository.instance;
      await repo.lookUp(call.number ?? '');
      id = repo.contactFor(call.number ?? '')?.id;
    }
    await Future.wait([all, if (id != null) load(id)]);
    if (id != null) {
      if (_buttons[id] case final own? when !_ready.contains(call.id)) _answers[call.id] = own;
      final pick = _stored[id] ?? _stored['all'];
      await Future.wait([loadTones(id), if (pick?.kind == BackgroundKind.contactPhoto) loadPhoto(id)]);
    }
    final look = lookFor(id, seed);
    await CallPictures.instance.load(look);
    if (call.state == CallState.ringing) TelecomBridge.instance.callBackgroundReady();
    _report(_stored[id] ?? _stored['all'], answerStyle(call.id));
  }

  /// A new call after the phone was idle: everything is read afresh.
  void newCall() {
    _round++;
    for (final kept in [_stored, _kept, _buttons, _answers, _photos, _tones, _loads]) {
      kept.clear();
    }
    _ready.clear();
    _asked.clear();
    CallPictures.instance.clear();
  }

  /// The phone is idle and the call screen gone: everything loaded for it goes.
  void forget() {
    newCall();
    notifyListeners();
  }

  // --- Reading -----------------------------------------------------------------

  /// Reads [scope]'s background, once. Never throws: what can't be read shows the default.
  Future<void> load(String scope) => _loads[scope] ??= _read(scope).whenComplete(notifyListeners);

  Future<void> _read(String scope) async {
    final round = _round;
    try {
      await _folder();
      final prefs = DialerPrefs.instance;
      final (saved, kept, buttons) = await (
        prefs.callBackground(scope),
        prefs.keptCallPhoto(scope),
        scope == 'all' ? Future<String?>.value() : prefs.contactAnswerStyle(scope),
      ).wait;
      if (round != _round) return;
      final background = CallBackground.parse(saved);
      if (background == null && saved != null) {
        reportFailure('call_bg_read', const FormatException('saved value'), StackTrace.current);
      }
      _stored[scope] = background;
      _buttons[scope] = buttons;
      // The photo in use is the one to keep.
      _kept[scope] = background?.kind == BackgroundKind.photo ? background : CallBackground.parse(kept);
    } catch (error, stack) {
      if (round == _round) _loads.remove(scope); // the next ask reads again
      reportFailure('call_bg_read', error, stack);
    }
  }

  /// Reads every loaded background again (the main app may have changed them).
  Future<void> refresh() async {
    await Future.wait(_stored.keys.toList().map(_read));
    notifyListeners();
  }

  Future<void> loadPhoto(String contactId) => _loads[('photo', contactId)] ??= () async {
    final round = _round;
    final photo = await ContactsRepository.instance.fullPhoto(contactId);
    if (round != _round) return; // the call ended: the next one loads it again
    _photos[contactId] = photo;
    notifyListeners();
  }();

  /// Reads the contact's photo colours from its thumbnail, shrunk to 16 px.
  Future<void> loadTones(String contactId) => _loads[('tones', contactId)] ??= () async {
    final round = _round;
    final thumbnail = await ContactsRepository.instance.thumbnail(contactId);
    final tones = thumbnail == null ? null : await tonesOf(thumbnail);
    // No photo, or none we can read: the name's colour stays.
    if (round != _round || tones == null) return;
    _tones[contactId] = tones;
    notifyListeners();
  }();

  /// [photo]'s main colours; null when it can't be decoded.
  static Future<List<Color>?> tonesOf(Uint8List photo) async {
    try {
      final codec = await ui.instantiateImageCodec(photo, targetWidth: 16, targetHeight: 16);
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      final tones = pixels == null ? null : photoTones(pixels.buffer.asUint8List(), image.width, image.height);
      image.dispose();
      return tones;
    } on Exception {
      return null;
    }
  }

  // --- Saving ------------------------------------------------------------------

  /// The whole photo behind [photo], or the framed part when that's all there is (picked before
  /// originals were kept, or restored without it): then [whole] is false.
  Future<({Uint8List bytes, bool whole})> original(CallBackground photo) async {
    final whole = File('${await _originals()}/${photo.file}');
    if (await whole.exists()) return (bytes: await whole.readAsBytes(), whole: true);
    return (bytes: await File('${await _folder()}/${photo.file}').readAsBytes(), whole: false);
  }

  /// Saves [scope]'s choices together: the [background] (null: the default, or for a contact the
  /// one for all calls) and the [photo] kept for Your photo, which [framed] replaces. The files it
  /// replaces go once the new choice is saved; if anything fails, nothing has changed.
  Future<void> save(String scope, CallBackground? background, {CallBackground? photo, FramedPhoto? framed}) async {
    final (dir, full) = (await _folder(), await _originals());
    var kept = photo;
    if (framed == null && photo != null && !photo.file!.startsWith('$scope-')) {
      // All calls' photo becoming a contact's own: a copy, so changing one leaves the other.
      framed = FramedPhoto(await File('$dir/${photo.file}').readAsBytes(), photo.framing);
    }
    if (framed != null) {
      // A new name each time, so no engine shows the old picture for it.
      final name = '$scope-${DateTime.now().millisecondsSinceEpoch}.jpg';
      await Directory(dir).create(recursive: true);
      try {
        await File('$dir/$name').writeAsBytes(framed.jpeg, flush: true);
      } catch (_) {
        await _delete('$dir/$name');
        rethrow;
      }
      await _keepOriginal(full, name, framed, photo);
      kept = CallBackground.photo(
        name,
        blur: photo?.blur ?? 0,
        style: photo?.style ?? PhotoStyle.original,
        tint: photo?.tint ?? ButtonTint.main,
        framing: framed.framing,
      );
    }
    final chosen = background?.kind == BackgroundKind.photo ? kept : background;
    // The kept photo first: if the second fails, the call screen's choice is still the old one.
    await DialerPrefs.instance.setKeptCallPhoto(scope, kept?.stored);
    await DialerPrefs.instance.setCallBackground(scope, chosen?.stored);
    _stored[scope] = chosen;
    _kept[scope] = kept;
    _report(chosen);
    for (final folder in [dir, full]) {
      await _sweep(folder, scope, keep: kept?.file);
    }
    notifyListeners();
  }

  /// Saves [contactId]'s own answer buttons; null for the same as all calls.
  Future<void> saveButtons(String contactId, String? style) async {
    await DialerPrefs.instance.setContactAnswerStyle(contactId, style);
    _buttons[contactId] = style;
  }

  /// Only for zooming back out later: without it the photo is saved all the same.
  static Future<void> _keepOriginal(String full, String name, FramedPhoto framed, CallBackground? before) async {
    try {
      await Directory(full).create(recursive: true);
      if (framed.original case final original?) {
        await File('$full/$name').writeAsBytes(original, flush: true);
      } else if (before != null) {
        final old = File('$full/${before.file}');
        if (await old.exists()) await old.copy('$full/$name');
      }
    } on FileSystemException catch (error, stack) {
      await _delete('$full/$name');
      reportFailure('call_bg_save_original', error, stack);
    }
  }

  /// Deletes [scope]'s files that nothing points to any more, ones a crash left behind included.
  static Future<void> _sweep(String folder, String scope, {String? keep}) async {
    try {
      final files = Directory(folder);
      if (!await files.exists()) return;
      await for (final file in files.list()) {
        final name = file.path.split(RegExp(r'[/\\]')).last;
        if (name.startsWith('$scope-') && name != keep) await _delete(file.path);
      }
    } on FileSystemException {
      // The next save tries again.
    }
  }

  static Future<void> _delete(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  /// What was showing, on every later report. Only our own names for it, never whose it was.
  static void _report(CallBackground? background, [String? answerStyle]) {
    final b = background ?? const CallBackground.gradient();
    reportKeys({
      'bg_kind': b.kind.name,
      'bg_pattern': b.pattern.name,
      'bg_colour': b.colour.startsWith('#') ? 'custom' : b.colour,
      'bg_blur': '${b.blur}',
      'bg_style': b.style.name,
      'answer_style': answerStyle ?? DialerPrefs.instance.answerStyle.value,
      'call_effects': DialerPrefs.instance.callEffects.value,
    });
  }
}

/// How large a picked photo is kept: about 8 megapixels, or as much more as a very wide or tall one
/// needs to fill any phone's screen.
({int width, int height}) keptPhotoSize(int width, int height) {
  final fills = math.max(1440 / width, 3200 / height);
  final scale = math.min(1.0, math.max(fills, math.sqrt(8000000 / (width * height))));
  return (width: math.max(1, (width * scale).round()), height: math.max(1, (height * scale).round()));
}
