import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';

import '../../core/telecom/call_info.dart';
import '../../core/telecom/telecom_bridge.dart';
import '../../l10n/l10n.dart';
import '../../widgets/squircle.dart';
import 'call_controls.dart';
import 'call_screen_widgets.dart' show callerName;

/// Whether [call]'s carrier video shows: placing it or live, not ringing (the camera waits for
/// Answer) or ended.
bool showsVideo(CallInfo call) =>
    call.isVideo &&
    switch (call.state) {
      CallState.dialing || CallState.connecting || CallState.active || CallState.holding => true,
      _ => false,
    };

/// Whether [call] sends a picture of theirs: not when only we send (`tx`) or it's paused.
bool _theirs(CallInfo call) => !call.peerSize.isEmpty && (call.video == 'bidirectional' || call.video == 'rx');

/// Whether a tap on the tile put our camera big and theirs in the tile (only while our camera is on).
bool _swapped(CallInfo call) => VideoPreview.swapped.value == call.id && call.cameraOn;

/// [texture] filling its box, cropped to cover it at its frames' [size].
Widget _fill(int texture, Size size) => FittedBox(
  fit: BoxFit.cover,
  clipBehavior: Clip.hardEdge,
  child: SizedBox(width: size.width, height: size.height, child: Texture(textureId: texture)),
);

/// A carrier video call's picture: the other side (or our camera, swapped), filling the screen
/// under the header and controls. Android's IMS stack draws it into a texture of this engine
/// (`VideoCalls.kt`).
class VideoCallView extends StatefulWidget {
  const VideoCallView({super.key, required this.call});

  final CallInfo call;

  @override
  State<VideoCallView> createState() => _VideoCallViewState();
}

class _VideoCallViewState extends State<VideoCallView> {
  (int, int)? _textures;

  @override
  void initState() {
    super.initState();
    TelecomBridge.instance.videoTextures(widget.call.id).then((t) {
      if (mounted) setState(() => _textures = t);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    final t = _textures;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        if (t != null)
          ValueListenableBuilder(
            valueListenable: VideoPreview.swapped,
            builder: (context, _, _) => _swapped(call)
                ? _Camera(call: call, texture: t.$2)
                : _theirs(call)
                ? _fill(t.$1, call.peerSize)
                : const SizedBox.shrink(),
          ),
        // Shade at the top and bottom, so the caller's name and the controls stay readable.
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xB3000000)],
                stops: [0, .28, .55, 1],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Our camera's picture. Flipping: the old camera's last frames would show turned for the new
/// one, so it fades out until the new camera's frames have arrived.
class _Camera extends StatefulWidget {
  const _Camera({required this.call, required this.texture});

  final CallInfo call;
  final int texture;

  @override
  State<_Camera> createState() => _CameraState();
}

class _CameraState extends State<_Camera> {
  bool _flipping = false;
  Timer? _flip;

  @override
  void didUpdateWidget(_Camera oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.call.frontCamera == widget.call.frontCamera) return;
    _flipping = true;
    _flip?.cancel();
    _flip = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _flipping = false);
    });
  }

  @override
  void dispose() {
    _flip?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: _flipping ? 0 : 1,
    // Out at once (the stale frames mustn't show), back in gently.
    duration: _flipping || MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
    child: _fill(widget.texture, VideoPreview.upright(widget.call)),
  );
}

/// Our camera's preview, a rounded tile ([PreviewLayer] moves it); a tap swaps it with the other side's
/// picture. It asks for the same textures as [VideoCallView] (made once per call).
class VideoPreview extends StatefulWidget {
  const VideoPreview({super.key, required this.call});

  final CallInfo call;

  /// The call whose pictures are swapped: ours full screen, theirs in the tile.
  static final swapped = ValueNotifier<String?>(null);

  static const _width = 104.0;

  /// The camera's frame size, as it arrives (portrait until the camera says).
  static Size _frame(CallInfo call) => call.previewSize.isEmpty ? const Size(480, 640) : call.previewSize;

  /// The camera's frame stood upright. The texture turns the frames by the sensor angle itself
  /// (as AOSP's TextureView), so only the shape swaps, as AOSP swaps the capabilities in portrait.
  @visibleForTesting
  static Size upright(CallInfo call) {
    final p = _frame(call);
    return (call.cameraRotation % 180 == 90) ? p.flipped : p;
  }

  /// The tile's height: our camera's upright shape at [_width].
  static double heightFor(CallInfo call) {
    final p = upright(call);
    return _width * p.height / p.width;
  }

  @override
  State<VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<VideoPreview> {
  (int, int)? _textures;

  @override
  void initState() {
    super.initState();
    TelecomBridge.instance.videoTextures(widget.call.id).then((t) {
      if (mounted) setState(() => _textures = t);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    final t = _textures;
    return Semantics(
      button: true,
      label: context.l10n.swapVideos,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => VideoPreview.swapped.value = VideoPreview.swapped.value == call.id ? null : call.id,
        child: SizedBox(
          width: VideoPreview._width,
          height: VideoPreview.heightFor(call),
          child: t == null
              ? null
              : ClipPath(
                  clipper: ShapeBorderClipper(shape: SquircleBorder(borderRadius: BorderRadius.circular(18))),
                  child: ValueListenableBuilder(
                    valueListenable: VideoPreview.swapped,
                    builder: (context, _, _) => !_swapped(call)
                        ? _Camera(call: call, texture: t.$2)
                        : _theirs(call)
                        ? _fill(t.$1, call.peerSize)
                        // Swapped while only we send: their side of the tile stays black.
                        : const ColoredBox(color: Colors.black),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Our camera's tile over the call screen: drag it anywhere, and a release flings it to a corner
/// (as FaceTime and WhatsApp). While the buttons show it keeps to [area], the space between the
/// caller and the buttons; while they're hidden, to the whole layer.
class PreviewLayer extends StatefulWidget {
  const PreviewLayer({super.key, required this.call, required this.area, required this.chromeShown});

  final CallInfo call;
  final GlobalKey area;
  final bool chromeShown;

  /// The corner a tile released at [center] with [velocity] (px/s) settles in: the one nearest the
  /// point it would coast to, at iOS's normal deceleration (0.998 a millisecond).
  @visibleForTesting
  static Alignment cornerFor(Offset center, Offset velocity, Rect bounds) {
    final to = center + velocity * (0.998 / (1 - 0.998) / 1000);
    return Alignment(to.dx < bounds.center.dx ? -1 : 1, to.dy < bounds.center.dy ? -1 : 1);
  }

  /// The call whose tile was moved, and to which corner (right above the buttons until then).
  static (String, Alignment)? _corner;

  @override
  State<PreviewLayer> createState() => _PreviewLayerState();
}

class _PreviewLayerState extends State<PreviewLayer> with TickerProviderStateMixin {
  static final _spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 250, ratio: .85);
  late final _x = AnimationController.unbounded(vsync: this);
  late final _y = AnimationController.unbounded(vsync: this);

  /// This layer's size and [PreviewLayer.area] in it, measured after each frame.
  Size? _size;
  Rect? _area;
  Offset? _to;
  bool _dragging = false;

  Alignment get _corner {
    final c = PreviewLayer._corner;
    return c != null && c.$1 == widget.call.id ? c.$2 : Alignment.bottomRight;
  }

  Size get _tile => Size(VideoPreview._width, VideoPreview.heightFor(widget.call));

  Rect _bounds(Size size) {
    final area = _area;
    return widget.chromeShown && area != null
        // Only its height: the column leaves the empty box no width.
        ? Rect.fromLTRB(0, area.top, size.width, area.bottom - 16)
        : Rect.fromLTRB(0, 0, size.width, size.height - 8);
  }

  /// Glides (or, after a fling, springs on with its [velocity]) into the corner.
  void _settle({Offset? velocity}) {
    final size = _size;
    if (size == null || _dragging) return;
    final to = _corner.inscribe(_tile, _bounds(size)).topLeft;
    if (to == _to && velocity == null) return;
    final first = _to == null;
    _to = to;
    if (first || MediaQuery.disableAnimationsOf(context)) {
      _x.value = to.dx;
      _y.value = to.dy;
    } else if (velocity != null) {
      _x.animateWith(SpringSimulation(_spring, _x.value, to.dx, velocity.dx));
      _y.animateWith(SpringSimulation(_spring, _y.value, to.dy, velocity.dy));
    } else {
      // The buttons showing or hiding, as the tile always moved with them.
      const duration = Duration(milliseconds: 380);
      _x.animateTo(to.dx, duration: duration, curve: Curves.easeOutCubic);
      _y.animateTo(to.dy, duration: duration, curve: Curves.easeOutCubic);
    }
  }

  /// Measures again after every frame that moved the area (the held card sliding in), so the
  /// tile follows it.
  void _measure() {
    if (!mounted) return;
    final me = context.findRenderObject() as RenderBox?;
    final area = widget.area.currentContext?.findRenderObject() as RenderBox?;
    if (me == null || !me.hasSize) return;
    final rect = area == null || !area.attached || !area.hasSize
        ? null
        : MatrixUtils.transformRect(area.getTransformTo(me), Offset.zero & area.size);
    if (me.size == _size && rect == _area) return;
    setState(() {
      _size = me.size;
      _area = rect;
    });
    _settle();
  }

  @override
  void didUpdateWidget(PreviewLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _settle();
  }

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    super.dispose();
  }

  void _release(Offset velocity) {
    _dragging = false;
    final size = _size;
    if (size == null) return;
    final center = Offset(_x.value, _y.value) + _tile.center(Offset.zero);
    PreviewLayer._corner = (widget.call.id, PreviewLayer.cornerFor(center, velocity, _bounds(size)));
    _settle(velocity: velocity);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return Stack(
      children: [
        if (_size != null)
          AnimatedBuilder(
            animation: Listenable.merge([_x, _y]),
            builder: (context, child) => Positioned(left: _x.value, top: _y.value, child: child!),
            child: GestureDetector(
              onPanStart: (_) {
                _dragging = true;
                _x.stop();
                _y.stop();
              },
              onPanUpdate: (d) {
                _x.value += d.delta.dx;
                _y.value += d.delta.dy;
              },
              onPanEnd: (d) => _release(d.velocity.pixelsPerSecond),
              onPanCancel: () => _release(Offset.zero),
              child: VideoPreview(key: ValueKey('preview-${widget.call.id}'), call: widget.call),
            ),
          ),
      ],
    );
  }
}

/// The other side asked to switch this voice call to video: Decline or Accept, in the held-call
/// card's look.
class VideoRequestCard extends StatelessWidget {
  const VideoRequestCard({super.key, required this.call, required this.onAccept});

  final CallInfo call;

  /// Accepting turns our camera on, so the call screen asks for it first.
  final VoidCallback onAccept;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return CallBody(
      radius: 28,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            const Icon(Icons.videocam_rounded, size: 22, color: Colors.white),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    callerName(l10n, call),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: Colors.white),
                  ),
                  const SizedBox(height: 2),
                  Text(l10n.videoRequest, style: const TextStyle(fontSize: 13, color: Colors.white60)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            VideoPill(label: l10n.decline, onTap: () => TelecomBridge.instance.videoRespond(call.id, accept: false)),
            const SizedBox(width: 6),
            VideoPill(label: l10n.accept, color: answerGreen, onTap: onAccept),
          ],
        ),
      ),
    );
  }
}

/// A small stadium button of the call screen (the held card's Switch pill).
class VideoPill extends StatelessWidget {
  const VideoPill({super.key, required this.label, required this.onTap, this.icon, this.color});

  final String label;
  final IconData? icon;
  final Color? color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 18, color: Colors.white), const SizedBox(width: 6)],
          Text(
            label,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white),
          ),
        ],
      ),
    );
    final tappable = GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: body);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: color == null
          // Frosted like SMS reply and the connected screen's buttons; the tap goes inside the body,
          // whose press would otherwise take it.
          ? CallBody(pill: true, child: tappable)
          : DecoratedBox(
              decoration: ShapeDecoration(color: color, shape: const StadiumBorder()),
              child: tappable,
            ),
    );
  }
}
