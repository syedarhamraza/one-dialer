import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../app/layout.dart';
import '../../core/crash_reporting.dart';
import '../../core/haptics/haptics.dart';
import '../../core/telecom/telecom_bridge.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/call_glass.dart';
import '../../widgets/editor_chrome.dart';
import '../../widgets/editor_glyphs.dart';
import '../../widgets/one_ui_toast.dart';
import '../../widgets/round_header_controls.dart';
import 'crop_math.dart';

/// Move and scale for a round photo: lets the user frame [photo] (JPEG bytes) and returns the framed
/// part as a JPEG of [aspect] (width / height), at most [max] px on its long side; null when cancelled.
Future<Uint8List?> cropPhoto(BuildContext context, Uint8List photo, {required double aspect, required int max}) async {
  final cut = await Navigator.of(context).push<CroppedPhoto>(
    MaterialPageRoute(
      builder: (_) => PhotoCropScreen(photo: photo, aspect: aspect, max: max),
    ),
  );
  return cut?.jpeg;
}

/// The framed part, and where in the photo it was.
typedef CroppedPhoto = ({Uint8List jpeg, CropFraming framing});

/// Always dark, in light mode too: the photo is judged against black, as in the call screen. Pops
/// with a [CroppedPhoto], or null when cancelled.
class PhotoCropScreen extends StatefulWidget {
  const PhotoCropScreen({
    super.key,
    required this.photo,
    required this.aspect,
    required this.max,
    this.start,
    this.over,
    this.onPreview,
  });

  final Uint8List photo;
  final double aspect;
  final int max;

  /// Opens framed like this; null shows all of the photo that fits.
  final CropFraming? start;

  /// What will sit on the photo where it's used, filling the frame; null marks a round avatar.
  final Widget? over;

  /// Shows the framed part where it's used, before it's chosen, out of the frame it's in here. Only
  /// with [over].
  final Future<void> Function(BuildContext context, Uint8List jpeg, Rect frame, double corner)? onPreview;

  @override
  State<PhotoCropScreen> createState() => _PhotoCropScreenState();
}

class _PhotoCropScreenState extends State<PhotoCropScreen> with SingleTickerProviderStateMixin {
  ui.Image? _image;
  late CropGeometry _geometry;

  /// What's on screen; null until the photo is decoded.
  final _view = ValueNotifier<CropView?>(null);

  /// The most pixels to decode for the page itself; the framed part is cut from the whole photo.
  static const _shownPixels = 8000000;

  /// The framed part is being cut out.
  bool _saving = false;

  /// Critically damped, so a photo springing back never overshoots into an empty edge.
  static final _springy = SpringDescription.withDampingRatio(mass: 1, stiffness: 320);
  late final _spring = AnimationController.unbounded(vsync: this)..addListener(_tick);
  late CropView _from, _target;

  /// Turning or resetting: every frame on the way is kept filled too.
  bool _keepFilled = false;

  // The gesture: where the fingers have put the photo, before the edges hold it back.
  late CropView _pulled;

  /// False once a button moved the photo from under the fingers: the rest of that gesture is ignored.
  bool _held = false;
  Offset _focal = Offset.zero;
  double _pinch = 1;

  bool get _ready => _image != null && !_saving;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _spring.dispose();
    _view.dispose();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      // Not through ImageCache: a photo this large would push everything else out of it.
      late Size whole;
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(widget.photo),
        // As sharp as a phone's screen shows, zoomed in too, at a third of a 20 MP photo's memory.
        getTargetSize: (width, height) {
          whole = Size(width.toDouble(), height.toDouble());
          final scale = math.min(1.0, math.sqrt(_shownPixels / (width * height)));
          return ui.TargetImageSize(
            width: math.max(1, (width * scale).round()),
            height: math.max(1, (height * scale).round()),
          );
        },
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      if (!mounted) return image.dispose();
      _geometry = CropGeometry(photo: whole, aspect: widget.aspect, max: widget.max);
      _view.value = _target = widget.start == null ? _geometry.start : _geometry.view(widget.start!);
      setState(() => _image = image);
    } on Exception catch (error, stack) {
      reportFailure('photo_decode', error, stack);
      if (!mounted) return;
      OneUIToast.show(context, context.l10n.photoUseFailed);
      _close();
    }
  }

  /// Only while on top: after Back this page is still mounted as it slides away, and a second pop
  /// would close the page under it.
  void _close([CroppedPhoto? result]) {
    if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop(result);
  }

  /// Cuts the framed part out and hands it to [then]; says so when it can't.
  Future<void> _cut(FutureOr<void> Function(CroppedPhoto cut) then) async {
    if (!_ready) return;
    Haptics.confirm();
    final view = _goal;
    final photo = _geometry.photo, crop = _geometry.crop(view), size = _geometry.output(view);
    setState(() => _saving = true);
    try {
      final jpeg = await TelecomBridge.instance.cropPhoto(
        widget.photo,
        // Fractions: a very wide photo may be decoded smaller here than it is.
        crop: Rect.fromLTRB(
          crop.left / photo.width,
          crop.top / photo.height,
          crop.right / photo.width,
          crop.bottom / photo.height,
        ),
        turns: view.turns.round() % 4,
        width: size.width,
        height: size.height,
      );
      if (mounted) await then((jpeg: jpeg!, framing: _geometry.framing(view)));
    } on PlatformException catch (error, stack) {
      reportFailure('photo_crop', error, stack);
      if (mounted) OneUIToast.show(context, context.l10n.photoUseFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _use() => _cut(_close);

  // --- Motion ------------------------------------------------------------------

  /// Where the photo is, or is on its way to: in bounds, at a whole turn.
  CropView get _goal {
    if (_spring.isAnimating) return _target;
    final view = _view.value!;
    return _geometry.clamp(CropView(centre: view.centre, scale: view.scale, turns: _target.turns));
  }

  void _settle(CropView to, {bool keepFilled = false}) {
    _target = to;
    _held = false;
    if (MediaQuery.disableAnimationsOf(context)) {
      _spring.stop();
      _view.value = to;
      return;
    }
    _from = _view.value!;
    _keepFilled = keepFilled;
    _spring.animateWith(
      SpringSimulation(_springy, 0, 1, 0, tolerance: const Tolerance(distance: .0005, velocity: .005), snapToEnd: true),
    );
  }

  void _tick() {
    final view = CropView.lerp(_from, _target, _spring.value);
    _view.value = _keepFilled ? _geometry.clamp(view) : view;
  }

  void _rotate() {
    if (!_ready) return;
    Haptics.tap();
    _settle(_geometry.rotated(_goal), keepFilled: true);
  }

  void _reset() {
    if (!_ready) return;
    Haptics.tap();
    // The short way round: from three quarter turns, one more.
    final view = _view.value!;
    _view.value = CropView(centre: view.centre, scale: view.scale, turns: view.turns - 4 * (view.turns / 4).round());
    _settle(_geometry.start, keepFilled: true);
  }

  /// A step of [by] frame widths and heights, or of [zoom], for screen readers and switches.
  void _nudge({Offset by = Offset.zero, double zoom = 1}) {
    if (!_ready) return;
    _settle(
      _geometry.clamp(_geometry.moved(_goal, from: Offset.zero, to: Offset(by.dx * widget.aspect, by.dy), zoom: zoom)),
      keepFilled: true,
    );
  }

  void _onStart(ScaleStartDetails details, Rect frame) {
    if (!_ready) return;
    // The photo is caught where it is, mid-spring too.
    final turns = _goal.turns;
    _spring.stop();
    _target = CropView(centre: _target.centre, scale: _target.scale, turns: turns);
    _pulled = _geometry.unstretch(_view.value!);
    _focal = _onFrame(details.localFocalPoint, frame);
    _pinch = 1;
    _held = true;
  }

  void _onUpdate(ScaleUpdateDetails details, Rect frame) {
    if (!_ready || !_held) return;
    final to = _onFrame(details.localFocalPoint, frame);
    final pinch = math.max(details.scale, .01); // 0 when both fingers meet
    _pulled = _geometry.moved(_pulled, from: _focal, to: to, zoom: pinch / _pinch);
    _focal = to;
    _pinch = pinch;
    _view.value = _geometry.stretch(_pulled);
  }

  void _onEnd(ScaleEndDetails details) {
    if (_ready && _held) _settle(_goal);
  }

  static Offset _onFrame(Offset point, Rect frame) => (point - frame.center) / frame.height;

  // --- Page --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) => Theme(
    data: OneUITheme.darkTheme,
    child: AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        // No title on screen: a screen reader still says what this page is.
        body: Semantics(
          namesRoute: true,
          scopesRoute: true,
          explicitChildNodes: true,
          label: context.l10n.photoMoveScale,
          child: LayoutBuilder(builder: (context, box) => _page(context, box.biggest)),
        ),
      ),
    ),
  );

  Widget _page(BuildContext context, Size size) =>
      widget.over == null ? _avatarPage(context, size) : _callPage(context, size);

  /// The photo, moved by touch, and [frame] over it.
  Widget _photo(BuildContext context, Rect frame) => Positioned.fill(
    child: Semantics(
      label: context.l10n.photoMoveHint,
      onIncrease: () => _nudge(zoom: 1.25),
      onDecrease: () => _nudge(zoom: .8),
      onScrollLeft: () => _nudge(by: const Offset(-.2, 0)),
      onScrollRight: () => _nudge(by: const Offset(.2, 0)),
      onScrollUp: () => _nudge(by: const Offset(0, -.2)),
      onScrollDown: () => _nudge(by: const Offset(0, .2)),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onScaleStart: (details) => _onStart(details, frame),
        onScaleUpdate: (details) => _onUpdate(details, frame),
        onScaleEnd: _onEnd,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _CropPainter(
              image: _image,
              // Drawn at its real size, however small it was decoded.
              photo: _image == null ? Size.zero : _geometry.photo,
              view: _view,
              frame: frame,
              corner: widget.over == null ? null : EditorFrame.cornerOf(frame.width),
            ),
          ),
        ),
      ),
    ),
  );

  /// [room]'s largest rectangle of the photo's shape.
  Rect _frameIn(Rect room) {
    final fitted = applyBoxFit(
      BoxFit.contain,
      Size(widget.aspect, 1),
      // A window too short for the controls keeps a small frame.
      Size(math.max(room.width, 80), math.max(room.height, 80)),
    ).destination;
    return Rect.fromCenter(center: room.center, width: fitted.width, height: fitted.height);
  }

  Widget _callPage(BuildContext context, Size size) {
    final l10n = context.l10n;
    final room = EditorChrome.room(context, size);
    // The hint keeps a line under the frame.
    final hint = 24 * MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3).scale(1);
    final frame = _frameIn(Rect.fromLTRB(room.left + 16, room.top, room.right - 16, room.bottom - hint));
    final corner = EditorFrame.cornerOf(frame.width);
    return Stack(
      children: [
        _photo(context, frame),
        Positioned.fromRect(
          rect: frame,
          child: IgnorePointer(
            child: EditorFrame(corner: corner, child: widget.over!),
          ),
        ),
        Positioned(
          left: room.left + 16,
          top: frame.bottom + 6,
          width: room.width - 32,
          height: hint - 6,
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(l10n.photoMoveHint, style: TextStyle(fontSize: 13, color: context.palette.textSecondary)),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: EditorChrome(
            title: EditorTitle(l10n.photoMoveScale),
            cancel: l10n.cancel,
            onCancel: _close,
            done: l10n.done,
            onDone: _ready ? _use : null,
            tools: [
              EditorTool(icon: const EditorGlyph(EditorIcon.reset), label: l10n.photoReset, onTap: _reset),
              EditorTool(icon: const EditorGlyph(EditorIcon.rotate), label: l10n.photoRotate, onTap: _rotate),
              if (widget.onPreview case final preview?)
                EditorTool(
                  icon: const EditorGlyph(EditorIcon.preview),
                  label: l10n.callBackgroundPreview,
                  onTap: () => _cut((cut) => preview(context, cut.jpeg, frame, corner)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _avatarPage(BuildContext context, Size size) {
    final padding = MediaQuery.paddingOf(context);
    final header = padding.top + 8,
        pill = kFloatingNavBarHeight * navBarScale(context),
        bottom = padding.bottom + kNavBarVerticalPadding;
    final room = Rect.fromLTRB(
      padding.left + 16,
      header + 48 * headerScale(context) + 16,
      size.width - padding.right - 16,
      size.height - bottom - pill - 16,
    );
    final frame = _frameIn(room);
    return Stack(
      children: [
        _photo(context, frame),
        Positioned(
          left: padding.left + 16,
          right: padding.right + 16,
          top: header,
          child: HeaderScaled(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                HeaderTextPill(label: context.l10n.cancel, onTap: _close),
                HeaderTextPill(label: context.l10n.done, onTap: _ready ? _use : null),
              ],
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: bottom,
          // Where the nav bar sits, at its size.
          child: Center(
            child: Transform.scale(
              scale: navBarScale(context),
              alignment: Alignment.bottomCenter,
              child: CallGlass(
                radius: kFloatingNavBarHeight / 2,
                child: SizedBox(
                  height: kFloatingNavBarHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Reset's glyph fills less of its box than Rotate's: these sizes draw both about 22 dp.
                        _tool(context, Icons.restart_alt_rounded, 31, context.l10n.photoReset, _reset),
                        _tool(context, Icons.rotate_90_degrees_cw_rounded, 26, context.l10n.photoRotate, _rotate),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Laid out like one of the nav bar's tabs (`OneUIFloatingNavBar`): keep the sizes the same.
  static Widget _tool(BuildContext context, IconData icon, double size, String label, VoidCallback onTap) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    // Again here: excluding the child's semantics drops its tap too.
    onTap: onTap,
    child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 72),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          // Large text shrinks to the bar's height.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 28,
                  child: OverflowBox(
                    minWidth: 0,
                    minHeight: 0,
                    maxWidth: size,
                    maxHeight: size,
                    child: Icon(icon, size: size, color: context.palette.textPrimary),
                  ),
                ),
                const SizedBox(height: 2),
                Text(label, maxLines: 1, style: TextStyle(fontSize: 12, color: context.palette.textPrimary)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// The photo under its frame: a square with its circle, dimmed outside them, or only the part in a call's
/// frame, rounded by [corner].
class _CropPainter extends CustomPainter {
  _CropPainter({
    required this.image,
    required this.photo,
    required this.view,
    required this.frame,
    required this.corner,
  }) : super(repaint: view);

  final ui.Image? image;
  final Size photo;
  final ValueNotifier<CropView?> view;
  final Rect frame;
  final double? corner;

  static final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..color = const Color(0xCCFFFFFF);

  @override
  void paint(Canvas canvas, Size size) {
    if ((image, view.value) case (final image?, final view?)) {
      canvas
        ..save()
        ..clipPath(
          corner == null
              ? (Path()..addRect(Offset.zero & size))
              : SquircleBorder.pathFor(BorderRadius.circular(corner!), frame),
        )
        ..translate(frame.center.dx, frame.center.dy)
        ..rotate(view.turns * math.pi / 2)
        ..scale(view.scale * frame.height)
        ..translate(-view.centre.dx, -view.centre.dy)
        ..drawImageRect(
          image,
          Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
          Offset.zero & photo,
          Paint()..filterQuality = FilterQuality.medium,
        )
        ..restore();
    }
    if (corner != null) return; // `EditorFrame` draws its edge
    void dimAround(Rect outer, RRect hole, Color color) =>
        canvas.drawDRRect(RRect.fromRectXY(outer, 0, 0), hole, Paint()..color = color);
    dimAround(Offset.zero & size, RRect.fromRectXY(frame, 0, 0), const Color(0xB3000000));
    // The corners stay readable: the saved photo is the whole square.
    dimAround(frame, RRect.fromRectXY(frame, frame.width / 2, frame.height / 2), const Color(0x59000000));
    canvas
      ..drawOval(frame, _line)
      ..drawRect(frame, _line);
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.image != image || old.photo != photo || old.frame != frame || old.corner != corner;
}
