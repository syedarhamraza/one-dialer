import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../theme/one_ui_theme.dart';

/// Samsung One UI Status Bar Scrim (Edge-to-Edge Progressive Blur & Gradient Scrim).
///
/// Prevents scrolling cards and text from clashing with the white system status bar
/// icons (clock, battery, Wi-Fi).
/// Extends gracefully past the status bar (topPadding + 20px) with a multi-stop OLED
/// gradient and progressive backdrop blur to ensure fluid, seamless dissolution.
class OneUIStatusBarScrim extends StatelessWidget {
  final double? height;
  final bool isVisible;

  const OneUIStatusBarScrim({super.key, this.height, this.isVisible = true});

  /// ColorOS 17's header tint: dark enough under the status bar icons, gone by the bottom.
  static const LinearGradient topGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xCC000000), Color(0x8C000000), Color(0x33000000), Colors.transparent],
    stops: [0.0, 0.4, 0.75, 1.0],
  );

  /// Fades the blur out (shaders/progressive_blur.frag). A ShaderMask can't: around a
  /// BackdropFilter it cuts the blur off from the backdrop.
  static final Future<FragmentShader?> _fade = ImageFilter.isShaderFilterSupported
      ? FragmentProgram.fromAsset('shaders/progressive_blur.frag')
            .then<FragmentShader?>((program) => program.fragmentShader(), onError: (_) => null)
      : Future.value(null);

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    return AnimatedBuilder(
      animation: Listenable.merge([
        OneUIEffectsController.instance,
        route?.animation,
        route?.secondaryAnimation,
        route?.navigator?.userGestureInProgressNotifier,
      ]),
      builder: (context, _) {
        // While its page slides (or another slides over it) only the tint shows: on the Galaxy S25
        // the two pages' blurs drew the slide's first frames in 25 ms, against 8.3 at 120 Hz.
        final sliding =
            (route?.animation?.isAnimating ?? false) ||
            (route?.secondaryAnimation?.isAnimating ?? false) ||
            (route?.navigator?.userGestureInProgress ?? false);
        final isEnabled = isVisible;
        if (!isEnabled) return const SizedBox.shrink();

        final topPadding = MediaQuery.of(context).padding.top;
        // Covers the round Back button row (8 + 48) and fades out 24 below it.
        final scrimHeight = height ?? topPadding + 80.0;

        return IgnorePointer(
          child: SizedBox(
            height: scrimHeight,
            width: double.infinity,
            child: FutureBuilder(
              future: _fade,
              builder: (context, fade) {
                // Full effects: a light blur everywhere; the shader adds up to sigma 12 more toward
                // the top. Reduced: one even (and cheaper) blur that the shader only fades out.
                final fx = OneUIEffectsController.instance;
                final full = fx.isFull;
                final sigma = full ? 7.0 : 16.0;
                final blur = ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror);
                // Physical pixels per layout unit (the app is laid out at DesignWidth and scaled).
                final pixels = View.of(context).physicalSize.width / MediaQuery.sizeOf(context).width;
                fade.data
                  ?..setFloat(2, scrimHeight * pixels)
                  ..setFloat(3, full ? 12 * pixels : 0);
                return Stack(
                  children: [
                    // Until the shader loads (or without Impeller, with effects off, or sliding) only the tint shows.
                    if (fade.data case final shader? when !fx.isOff && !sliding)
                      Positioned.fill(
                        child: ClipRect(
                          child: BackdropFilter.grouped(
                            filter: ImageFilter.compose(outer: ImageFilter.shader(shader), inner: blur),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    Positioned.fill(
                      child: DecoratedBox(decoration: BoxDecoration(gradient: context.palette.tint(topGradient))),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
