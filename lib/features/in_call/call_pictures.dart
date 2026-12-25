import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show Matrix4, WidgetsBinding;

import '../../core/crash_reporting.dart';
import '../../l10n/l10n.dart';
import 'call_gradients.dart';

/// How a photo background is coloured.
enum PhotoStyle { original, glow, mono }

/// Where the glass call buttons and the lower fades take their colour from over a photo, at full
/// call screen effects.
enum ButtonTint {
  /// The colour most of the photo has.
  main,

  /// The one that stands out the most, on however little of it.
  vivid,

  /// What's behind the buttons.
  blend,

  /// None: plain glass.
  clear;

  String label(AppLocalizations l10n) => switch (this) {
    main => l10n.buttonTintMain,
    vivid => l10n.buttonTintVivid,
    blend => l10n.buttonTintBlend,
    clear => l10n.buttonTintClear,
  };
}

/// Everything the call screen draws behind a call: a gradient, or a [photo] over it.
@immutable
class CallLook {
  const CallLook(
    this.gradient, {
    this.photo,
    this.blur = 0,
    this.style = PhotoStyle.original,
    this.tint = ButtonTint.main,
  });

  /// Also what shows while [photo] loads, or when it can't.
  final CallGradient gradient;

  /// A [FileImage], [MemoryImage] or [AssetImage].
  final ImageProvider? photo;

  /// 0 (sharp) to 5.
  final int blur;
  final PhotoStyle style;

  /// For a [photo] only: a gradient's buttons are always in its own colour.
  final ButtonTint tint;

  CallLook withTint(ButtonTint tint) => CallLook(gradient, photo: photo, blur: blur, style: style, tint: tint);

  @override
  bool operator ==(Object other) =>
      other is CallLook &&
      other.gradient == gradient &&
      other.photo == photo &&
      other.blur == blur &&
      other.style == style &&
      other.tint == tint;

  @override
  int get hashCode => Object.hash(gradient, photo, blur, style, tint);
}

/// A wallpaper's deep colour for the call screen's lower fades: [tone]'s hue, dark enough under
/// white labels and kept a little saturated so it reads as the wallpaper's colour. [strength] 0 is grey.
Color callShade(Color tone, {double strength = 1}) {
  final hsl = HSLColor.fromColor(tone);
  return HSLColor.fromAHSL(1, hsl.hue, math.min(hsl.saturation, .6) * strength, .08).toColor();
}

/// Too grey to have a hue worth taking.
const _greyish = .15;

/// Too dark for one.
const _blackish = .08;

/// A photo's main colours ([rgba], [width] x [height]), one to four, the strongest first: not an
/// average (orange petals on green leaves would average to brown). Pixels are grouped by hue, each
/// group weighted by how many and how vivid; groups with at least a sixth of the leader's weight
/// count. A grey photo gives its grey.
///
/// To the [eye], a pixel counts as far as it looks from grey: a pale sky is quite saturated, but
/// hardly blue. [asIs] keeps the colours as dull as they are.
List<Color> photoTones(Uint8List rgba, int width, int height, {bool eye = false, bool asIs = false}) {
  const groups = 12;
  final weight = List.filled(groups, 0.0);
  final sums = List.generate(groups, (_) => [0.0, 0.0, 0.0]);
  var (r, g, b) = (0, 0, 0);
  for (var i = 0; i + 3 < rgba.length && i < width * height * 4; i += 4) {
    r += rgba[i];
    g += rgba[i + 1];
    b += rgba[i + 2];
    final (high, low) = (
      math.max(rgba[i], math.max(rgba[i + 1], rgba[i + 2])),
      math.min(rgba[i], math.min(rgba[i + 1], rgba[i + 2])),
    );
    final hsl = HSLColor.fromColor(Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]));
    // Near grey, near black or near white: no hue worth taking.
    if (hsl.saturation < _greyish || hsl.lightness < _blackish || hsl.lightness > .95) continue;
    final group = (hsl.hue / 360 * groups).floor() % groups;
    final w = eye ? (high - low) / 255 : hsl.saturation;
    weight[group] += w;
    sums[group][0] += rgba[i] * w;
    sums[group][1] += rgba[i + 1] * w;
    sums[group][2] += rgba[i + 2] * w;
  }
  final order = [
    for (var i = 0; i < groups; i++)
      if (weight[i] > 0) i,
  ]..sort((a, b) => weight[b].compareTo(weight[a]));
  if (order.isEmpty) {
    final n = math.max(1, width * height);
    return [_tone(Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n), vivid: false)];
  }
  final colours = [
    for (final i in order.where((i) => weight[i] >= weight[order.first] / 6).take(4))
      Color.fromARGB(255, sums[i][0] ~/ weight[i], sums[i][1] ~/ weight[i], sums[i][2] ~/ weight[i]),
  ];
  return asIs ? colours : [for (final colour in colours) _tone(colour, vivid: true)];
}

/// A photo colour at one lightness; a [vivid] one at least half saturated, so it shows.
Color _tone(Color colour, {required bool vivid}) {
  final hsl = HSLColor.fromColor(colour);
  return hsl.withSaturation(hsl.saturation.clamp(vivid ? .5 : 0.0, .62)).withLightness(.4).toColor();
}

/// How dark the black over a photo has to be for the white text on it to read (4.5:1), wherever
/// it's bright: measured once from a small copy.
@immutable
class PhotoMood {
  const PhotoMood({required this.shades, required this.top, required this.low, required this.any});

  /// Until it's measured, or if it can't be: enough for a white photo.
  static const unknown = PhotoMood(shades: {}, top: 1 - _grey, low: 1 - _grey, any: 1 - _grey);

  /// The brightest grey (sRGB) under text a little short of white, as the buttons' labels are.
  static const _grey = .41;

  /// Its deep colour ([callShade]) for each choice, as strong as the part of the photo that has any: a
  /// face in a grey street doesn't turn it all brown.
  final Map<ButtonTint, Color> shades;

  /// From here down, a photo is behind the call's buttons.
  static const _buttonsFrom = .55;

  /// The black needed behind the caller's lines, behind the call's controls, and anywhere at all.
  final double top, low, any;

  /// From a small copy of the photo as it shows on the screen: [rgba], [width] x [height].
  factory PhotoMood.of(Uint8List rgba, int width, int height, PhotoStyle style) {
    var (top, low, any) = (0.0, 0.0, 0.0);
    // Pixels with a colour and without, in the whole photo and behind the buttons.
    var (coloured, grey, colouredLow, greyLow) = (0, 0, 0, 0);
    final from = (height * _buttonsFrom).round();
    for (var y = 0; y < height; y++) {
      final at = (y + .5) / height;
      for (var x = 0; x < width; x++) {
        final i = (y * width + x) * 4;
        final shown = style.apply(rgba[i] / 255, rgba[i + 1] / 255, rgba[i + 2] / 255, (x + .5) / width, at);
        final light = _greyOf(shown);
        any = math.max(any, light);
        if (at <= .42) top = math.max(top, light);
        if (at >= .5) low = math.max(low, light);
        final hsl = HSLColor.fromColor(Color.from(alpha: 1, red: shown.$1, green: shown.$2, blue: shown.$3));
        if (hsl.lightness < _blackish) continue; // night around something bright has no say
        if (hsl.saturation < _greyish || hsl.lightness > .95) {
          grey++;
          if (y >= from) greyLow++;
        } else {
          coloured++;
          if (y >= from) colouredLow++;
        }
      }
    }
    // None at a twentieth, all of it from a quarter on.
    double strength(int coloured, int grey) => ((coloured / math.max(1, coloured + grey) - .05) / .2).clamp(0.0, 1.0);
    final all = strength(coloured, grey);
    final behind = Uint8List.sublistView(rgba, from * width * 4);
    double black(double grey) => math.max(0, 1 - _grey / math.max(grey, .01));
    return PhotoMood(
      shades: {
        ButtonTint.main: callShade(photoTones(rgba, width, height).first, strength: all),
        ButtonTint.vivid: callShade(photoTones(rgba, width, height, eye: true).first, strength: all),
        ButtonTint.blend: callShade(
          photoTones(behind, width, height - from, eye: true, asIs: true).first,
          strength: strength(colouredLow, greyLow),
        ),
        ButtonTint.clear: callShade(const Color(0xFF808080), strength: 0),
      },
      top: black(top),
      low: black(low),
      any: black(any),
    );
  }

  /// The grey as bright as this colour.
  static double _greyOf((double, double, double) c) {
    double linear(double v) => v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
    final l = .2126 * linear(c.$1) + .7152 * linear(c.$2) + .0722 * linear(c.$3);
    return l <= .0031308 ? l * 12.92 : 1.055 * math.pow(l, 1 / 2.4) - .055;
  }
}

/// Glow's warm light, on an ellipse 90% by 46% of the screen, 60% down: colours and how far out.
const _glowLight = [(Color(0x9EFFC482), .0), (Color(0x3DFF78BE), .45), (Color(0x00FF78BE), .76)];

extension on PhotoStyle {
  /// Row by row, for 0-255 channels; null leaves the photo as it is.
  List<double>? get matrix => switch (this) {
    PhotoStyle.original => null,
    PhotoStyle.glow => _colour(saturation: 1.3, gain: 1.08),
    PhotoStyle.mono => _colour(saturation: 0, gain: 1.08, offset: -.04 * 255),
  };

  /// One colour (0-1) as this style shows it at ([x], [y]) on the screen.
  (double, double, double) apply(double r, double g, double b, double x, double y) {
    final m = matrix;
    if (m == null) return (r, g, b);
    double row(int i) => (m[i] * r + m[i + 1] * g + m[i + 2] * b + m[i + 4] / 255).clamp(0.0, 1.0);
    final c = (row(0), row(5), row(10));
    if (this != PhotoStyle.glow) return c;
    final far = math.sqrt(math.pow((x - .5) / .9, 2) + math.pow((y - .6) / .46, 2));
    if (far >= _glowLight.last.$2) return c;
    final (from, to) = far < _glowLight[1].$2 ? (_glowLight[0], _glowLight[1]) : (_glowLight[1], _glowLight[2]);
    final glow = Color.lerp(from.$1, to.$1, (far - from.$2) / (to.$2 - from.$2))!;
    double screen(double under, double over) => under + over * glow.a * (1 - under);
    return (screen(c.$1, glow.r), screen(c.$2, glow.g), screen(c.$3, glow.b));
  }
}

/// A colour matrix: [saturation] (0 is grey), then every channel times [gain] plus [offset].
List<double> _colour({required double saturation, required double gain, double offset = 0}) {
  const l = [.2126, .7152, .0722];
  return [
    for (var row = 0; row < 3; row++) ...[
      for (var c = 0; c < 3; c++) gain * (l[c] * (1 - saturation) + (row == c ? saturation : 0)),
      0,
      offset,
    ],
    0, 0, 0, 1, 0, //
  ];
}

/// One photo background, ready to draw: decoded no larger than it shows, then blurred and coloured
/// once. The copies the controls and the dial pad need are made on first use.
class CallPhoto {
  CallPhoto._(this._source, this.blur, this.style, this.mood);

  final int blur;
  final PhotoStyle style;
  final PhotoMood mood;
  ui.Image? _source, _base, _frost, _soft;
  (ui.Size, bool)? _frostFor;
  bool _disposed = false;

  /// How much each blur step softens (design px) and darkens.
  static const sigma = [0.0, 5.0, 11.0, 18.0, 26.0, 36.0];
  static const dim = [0.0, .07, .14, .22, .30, .36];

  /// How soft the copies behind the controls and the dial pad are.
  static const _frostSigma = 22.0;

  /// Sharper than the frost: on a call the photo melts away under the controls.
  bool get frosts => sigma[blur] < _frostSigma;

  /// Design px per pixel of [image] when it fills the design screen.
  static double _scale(ui.Image image) =>
      math.max(CallGradient.size.width / image.width, CallGradient.size.height / image.height);

  /// The photo as chosen; null once it was let go.
  ui.Image? get base {
    if (_disposed) return null;
    if (_base case final base?) return base;
    final source = _source!;
    _source = null;
    if (blur == 0 && style == PhotoStyle.original) return _base = source;
    final size = Size(source.width.toDouble(), source.height.toDouble());
    final scale = _scale(source);
    final matrix = style.matrix;
    _base = _bake(source.width, source.height, (canvas) {
      final rect = Offset.zero & size;
      final paint = Paint();
      if (blur > 0) {
        final soft = sigma[blur] / scale;
        paint.imageFilter = ui.ImageFilter.blur(sigmaX: soft, sigmaY: soft, tileMode: TileMode.clamp);
      }
      if (matrix != null) paint.colorFilter = ColorFilter.matrix(matrix);
      final glow = style == PhotoStyle.glow;
      // Inverted for the light on it, see [unlit].
      if (glow) canvas.saveLayer(rect, Paint()..invertColors = true);
      canvas.saveLayer(rect, paint..invertColors = glow);
      // A little larger, so a blurred edge never shows.
      final grow = 1 + blur * .03;
      _draw(canvas, source, Rect.fromCenter(center: rect.center, width: size.width * grow, height: size.height * grow));
      canvas.restore();
      if (glow) {
        final shown = CallGradient.size / scale;
        canvas.drawRect(
          rect,
          Paint()
            ..blendMode = BlendMode.modulate
            ..shader = ui.Gradient.radial(
              Offset.zero,
              1,
              [for (final (colour, _) in _glowLight) unlit(colour)],
              [for (final (_, stop) in _glowLight) stop],
              TileMode.clamp,
              (Matrix4.translationValues(
                rect.center.dx,
                rect.center.dy + shown.height * .1,
                0,
              )..scaleByDouble(shown.width * .9, shown.height * .46, 1, 1)).storage,
            ),
        );
        canvas.restore();
      }
    });
    source.dispose();
    return _base;
  }

  /// Laid over [base] on a call, clear at the top and soft under the controls. [tint]ed (full call
  /// screen effects), it melts into the photo's own deep colour there, as on ColorOS.
  ui.Image? frost(Size size, {required bool tint}) {
    final base = this.base;
    if (base == null) return null;
    if (_frost != null && _frostFor == (size, tint)) return _frost;
    _frost?.dispose();
    _frostFor = (size, tint);
    final rect = Offset.zero & size;
    return _frost = _bake(size.width.ceil(), size.height.ceil(), (canvas) {
      void fadeIn(double from, double to) => canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(
            rect.topCenter,
            rect.bottomCenter,
            const [Color(0x00000000), Color(0xFF000000)],
            [from, to],
          ),
      );
      canvas.saveLayer(rect, Paint());
      // Tinted, twice as soft: the glass is see-through, and the photo's shapes showed through it.
      final soft = tint ? _frostSigma * 2 : _frostSigma;
      _blurred(canvas, base, rect, soft, Paint());
      if (tint) {
        // Under the controls it melts into a far wider blur, more saturated and darker.
        _blurred(
          canvas,
          base,
          rect,
          90,
          Paint()
            ..colorFilter = ColorFilter.matrix(_colour(saturation: 1.3, gain: .3))
            ..color = const Color(0xE6000000),
          after: () => fadeIn(.48, .8),
        );
      }
      // Clear under the name, solid just above the controls.
      fadeIn(.48, .68);
      canvas.restore();
    });
  }

  /// All of it soft, behind the open dial pad.
  ui.Image? soft(Size size) {
    final base = this.base;
    if (base == null) return null;
    if (_soft case final soft? when soft.width == size.width.ceil() && soft.height == size.height.ceil()) return soft;
    _soft?.dispose();
    return _soft = _bake(
      size.width.ceil(),
      size.height.ceil(),
      (canvas) => _blurred(canvas, base, Offset.zero & size, _frostSigma, Paint()),
    );
  }

  static void _blurred(Canvas canvas, ui.Image image, Rect rect, double sigma, Paint paint, {VoidCallback? after}) {
    canvas.saveLayer(
      rect,
      paint..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
    );
    paintCover(canvas, image, rect);
    after?.call();
    canvas.restore();
  }

  static ui.Image _bake(int width, int height, void Function(Canvas canvas) paint) {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    return image;
  }

  static void _draw(Canvas canvas, ui.Image image, Rect to) => canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    to,
    Paint()..filterQuality = FilterQuality.medium,
  );

  /// Roughly what its pictures take.
  int get _bytes => [_source, _base, _frost, _soft].fold(0, (sum, i) => sum + (i == null ? 0 : i.width * i.height * 4));

  void _dispose() {
    _disposed = true;
    for (final image in [_source, _base, _frost, _soft]) {
      image?.dispose();
    }
    _source = _base = _frost = _soft = null;
  }
}

/// Every background picture this engine holds, painted once and shared by whatever draws it.
class CallPictures extends ChangeNotifier {
  CallPictures._();

  static final instance = CallPictures._();

  /// What photos nobody shows may take, so stepping the Blur slider back and forth is instant.
  static const _spare = 24 << 20;

  final _photos = <Object, CallPhoto>{};
  final _loads = <Object, Future<void>>{};
  final _failed = <Object>{};
  final _users = <Object, int>{};
  final _gradients = <(CallGradient, bool), ui.Image>{};
  int _round = 0;

  /// Counts [clear]s: what was drawn before one must not stay on screen.
  int get round => _round;

  /// Two looks with the same picture share it, whatever gradient waits behind or tints its buttons.
  static Object _key(CallLook look) => (look.photo, look.blur, look.style);

  /// [look]'s photo once [load]ed; null while it loads, when it can't, or without one.
  CallPhoto? photo(CallLook look) => look.photo == null ? null : _photos[_key(look)];

  /// Whether [look]'s photo can't be shown, so its gradient does.
  bool failed(CallLook look) => _failed.contains(_key(look));

  /// Keeps [look]'s photo while something shows it; each one is matched by a [release].
  void hold(CallLook look) {
    if (look.photo != null) _users.update(_key(look), (n) => n + 1, ifAbsent: () => 1);
  }

  void release(CallLook look) {
    if (look.photo == null) return;
    final key = _key(look);
    final left = (_users.remove(key) ?? 1) - 1;
    if (left > 0) _users[key] = left;
    _trim();
  }

  /// The longest unused photos go once they take more than [_spare].
  void _trim() {
    final idle = [
      for (final key in _photos.keys)
        if (!_users.containsKey(key)) key,
    ];
    var bytes = idle.fold(0, (sum, key) => sum + _photos[key]!._bytes);
    for (final key in idle) {
      if (bytes <= _spare) return;
      bytes -= _photos[key]!._bytes;
      _photos.remove(key)!._dispose();
    }
  }

  /// Decodes [look]'s photo; done too when it can't be ([failed]). Never throws.
  Future<void> load(CallLook look) {
    final key = _key(look);
    if (look.photo == null || _photos.containsKey(key) || _failed.contains(key)) return Future.value();
    return _loads[key] ??= _load(look, key).whenComplete(() {
      // Not returned: it's this very future, which would then wait for itself.
      _loads.remove(key);
    });
  }

  Future<void> _load(CallLook look, Object key) async {
    final round = _round;
    try {
      final (image, mood) = await (
        _decode(look.photo!, look.blur == 0 ? _screen : CallGradient.size),
        _measure(look.photo!, look.style),
      ).wait;
      if (round != _round) return image.dispose();
      _photos[key] = CallPhoto._(image, look.blur, look.style, mood);
      _trim();
    } catch (error, stack) {
      if (round != _round) return;
      _failed.add(key);
      reportFailure('call_bg_decode', error, stack);
    }
    notifyListeners();
  }

  /// The screen upright, in pixels: a sharp photo is decoded to fill it, and no larger.
  static Size get _screen {
    final screen = WidgetsBinding.instance.platformDispatcher.views.firstOrNull?.display.size ?? Size.zero;
    if (screen.isEmpty) return const Size(1080, 2340);
    final fit = math.min(1.0, 2400 / screen.longestSide);
    return Size(screen.shortestSide * fit, screen.longestSide * fit);
  }

  static Future<ui.ImmutableBuffer> _bytes(ImageProvider photo) => switch (photo) {
    FileImage(:final file) => ui.ImmutableBuffer.fromFilePath(file.path),
    MemoryImage(:final bytes) => ui.ImmutableBuffer.fromUint8List(bytes),
    AssetImage(:final keyName) => rootBundle.loadBuffer(keyName),
    _ => throw UnsupportedError('photo'),
  };

  /// [photo] no larger than fills [cover]. Not through the image cache, which would keep it.
  static Future<ui.Image> _decode(ImageProvider photo, Size cover) async {
    final codec = await ui.instantiateImageCodecWithSize(
      await _bytes(photo),
      getTargetSize: (width, height) {
        final scale = math.min(1.0, math.max(cover.width / width, cover.height / height));
        return ui.TargetImageSize(
          width: math.max(1, (width * scale).round()),
          height: math.max(1, (height * scale).round()),
        );
      },
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<PhotoMood> _measure(ImageProvider photo, PhotoStyle style) async {
    // The part that shows on an upright screen, about 30 design px to the pixel.
    const width = 14, height = 31;
    try {
      final image = await _decode(photo, const Size(width + .0, height + .0));
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      final (w, h) = (image.width, image.height);
      image.dispose();
      final part = Alignment.center.inscribe(
        applyBoxFit(BoxFit.cover, Size(w + .0, h + .0), const Size(width + .0, height + .0)).source,
        Offset.zero & Size(w + .0, h + .0),
      );
      final shown = Uint8List(width * height * 4);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final fromX = (part.left + part.width * (x + .5) / width).floor().clamp(0, w - 1);
          final fromY = (part.top + part.height * (y + .5) / height).floor().clamp(0, h - 1);
          for (var c = 0; c < 4; c++) {
            shown[(y * width + x) * 4 + c] = pixels!.getUint8((fromY * w + fromX) * 4 + c);
          }
        }
      }
      return PhotoMood.of(shown, width, height, style);
    } catch (_) {
      return PhotoMood.unknown; // darker than it may need, never unreadable
    }
  }

  /// [gradient] as a picture; [small] for the colour strip's thumbnails.
  ui.Image gradient(CallGradient gradient, {bool small = false}) {
    final key = (gradient, small);
    final kept = _gradients.remove(key);
    if (kept != null) return _gradients[key] = kept;
    final same = [
      for (final k in _gradients.keys)
        if (k.$2 == small) k,
    ];
    if (same.length >= (small ? 60 : 6)) _gradients.remove(same.first)!.dispose();
    final scale = small ? .25 : 1.0;
    return _gradients[key] = CallPhoto._bake(
      (CallGradient.size.width * scale).ceil(),
      (CallGradient.size.height * scale).ceil(),
      (canvas) => gradient.paint(canvas..scale(scale)),
    );
  }

  /// [look]'s photo as a picture of about [width] px, for a choice's thumbnail; the caller lets it go.
  static Future<ui.Image?> thumbnail(CallLook look, {double width = 210}) async {
    try {
      final small = await _decode(look.photo!, Size(width, width / CallGradient.size.aspectRatio));
      return CallPhoto._(small, look.blur, look.style, PhotoMood.unknown).base;
    } on Exception {
      return null;
    }
  }

  /// Lets the pictures go: the call screen's engine outlives the call. Drawn again when needed. Only
  /// the last gradient stays (1.6 MB): the next call mostly has the same, and painting it again held
  /// up that call's first frame.
  void clear() {
    _round++;
    for (final photo in _photos.values) {
      photo._dispose();
    }
    final last = _gradients.keys.where((key) => !key.$2).lastOrNull;
    _gradients.removeWhere((key, image) {
      if (key == last) return false;
      image.dispose();
      return true;
    });
    _photos.clear();
    _failed.clear();
    _loads.clear();
  }
}

/// [image] filling [rect], as `BoxFit.cover` would.
void paintCover(Canvas canvas, ui.Image image, Rect rect, {double opacity = 1}) {
  final size = Size(image.width.toDouble(), image.height.toDouble());
  final part = applyBoxFit(BoxFit.cover, size, rect.size).source;
  canvas.drawImageRect(
    image,
    Alignment.center.inscribe(part, Offset.zero & size),
    rect,
    Paint()
      ..filterQuality = FilterQuality.low
      ..color = Color.fromRGBO(0, 0, 0, opacity),
  );
}
