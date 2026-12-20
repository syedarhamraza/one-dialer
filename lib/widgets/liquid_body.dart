import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../core/prefs/dialer_prefs.dart';
import '../theme/one_ui_theme.dart';
import 'one_ui_floating_menu.dart';

/// Floating chrome's body at Settings › "Glass style" › Liquid glass
/// (`OneUIEffectsController.isLiquid`): the glass package's container in the
/// Glass effect quality picked in Settings, squircle-ended with [radius].
Widget liquidBody(
  BuildContext context, {
  required double radius,
  double? width,
  double? height,
  EdgeInsetsGeometry? padding,
  AlignmentGeometry? alignment,
  Widget child = const SizedBox.expand(),
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return glassPixelRatio(
    context,
    GlassContainer(
      width: width,
      height: height,
      padding: padding,
      alignment: alignment,
      shape: LiquidRoundedSuperellipse(borderRadius: radius),
      settings: dark ? LiquidGlassSettings.ios27Dark : LiquidGlassSettings.ios27Light,
      quality: liquidQuality(),
      useOwnLayer: true,
      // The content keeps DesignWidth's ratio, which images rasterize at.
      child: MediaQuery(data: MediaQuery.of(context), child: child),
    ),
  );
}

/// Liquid glass on a button ([CallGlass]): the glass package's own button, as the Calls ⋮ is (its
/// Apple Messages demo's settings, in the Glass effect quality picked in Settings), around [child]. Not inside [PressGlow]: the package draws glass
/// nested in another glass button flatter, without its lit rim and shadow. The control in [child]
/// takes the taps; the button only presses.
Widget liquidButton(BuildContext context, {required double radius, required Widget child}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return glassPixelRatio(
    context,
    GlassButton.custom(
      onTap: _noTap,
      excludeFromSemantics: true,
      canRequestFocus: false,
      shape: radius >= 999 ? const LiquidOval() : LiquidRoundedSuperellipse(borderRadius: radius),
      quality: liquidQuality(),
      useOwnLayer: true,
      ambientBaseLight: dark ? 0.0 : 0.25,
      // The content keeps DesignWidth's ratio, which images rasterize at.
      child: MediaQuery(data: MediaQuery.of(context), child: child),
    ),
  );
}

void _noTap() {}

/// The screen's real pixel ratio for the glass package under `DesignWidth`: the package places its
/// shader with the full transform to the screen (which already holds DesignWidth's scale) times the
/// MediaQuery ratio, so DesignWidth's scaled ratio applied the scale twice and pulled every glass
/// shape toward the top-left on phones not 420 dp wide (the Galaxy S25).
Widget glassPixelRatio(BuildContext context, Widget child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(devicePixelRatio: View.of(context).devicePixelRatio),
  child: child,
);

/// Liquid glass's ⋮ (a test): the glass package's teardrop menu, set up as in its Apple Messages
/// demo's filter menu (in the Glass effect quality picked in Settings), with our [items].
// Its open menu is an OverlayPortal child, so it takes the ratio from here too.
Widget liquidMoreButton(BuildContext context, {required String tooltip, required List<OneUIFloatingMenuItem> items}) =>
    glassPixelRatio(
      context,
      GlassMenu(
        menuWidth: 240,
        menuBorderRadius: 32,
        quality: liquidQuality(),
        triggerBuilder: (context, toggleMenu) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return GlassButton(
            onTap: toggleMenu,
            label: tooltip,
            width: 44,
            height: 44,
            shape: const LiquidOval(),
            quality: liquidQuality(),
            useOwnLayer: true,
            persistPressOnDrag: true,
            ambientBaseLight: isDark ? 0.0 : 0.25,
            icon: Icon(Icons.more_vert_rounded, color: context.palette.textPrimary, size: 26),
          );
        },
        items: [for (final item in items) GlassMenuItem(title: item.label, enabled: item.enabled, onTap: item.onTap)],
      ),
    );

/// Settings › "Glass effect": `premium`, `standard`, or `auto`, which asks for premium and lets
/// [LiquidQualityScope] cap it to what the phone keeps up with.
GlassQuality liquidQuality() => switch (DialerPrefs.instance.navGlass.value) {
  'standard' => GlassQuality.standard,
  _ => GlassQuality.premium,
};

/// Glass effect › Automatic: the glass package times the first frames and keeps watching (heat
/// throttling), capping every liquid surface between full refraction and Light. It first drops only
/// the iOS 27 frost (`frostStep`), and never below Light: minimal glass is a plain frosted tint,
/// which Glass style › Frosted already is. Present only while it's picked; the [GlobalKey] keeps the
/// app's state when it comes and goes.
class LiquidQualityScope extends StatefulWidget {
  const LiquidQualityScope({super.key, required this.child});

  final Widget child;

  @override
  State<LiquidQualityScope> createState() => _LiquidQualityScopeState();
}

class _LiquidQualityScopeState extends State<LiquidQualityScope> {
  final _app = GlobalKey();

  /// The shortest frame budget seen: adaptive-refresh phones drop to 60 Hz when idle, and a new
  /// budget would restart the scope's warm-up (and could flip its quality) on every switch.
  int _frameMs = 16;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: OneUIEffectsController.instance,
    builder: (context, _) {
      final app = KeyedSubtree(key: _app, child: widget.child);
      if (!OneUIEffectsController.instance.isLiquid || DialerPrefs.instance.navGlass.value != 'auto') return app;
      // The package targets 60 Hz (16 ms); at 120 Hz that kept premium on a Snapdragon 7+ Gen 3
      // rastering 27 ms frames (p95), so the budget and the warm-up thresholds follow the display.
      final hz = View.of(context).display.refreshRate;
      final frameMs = _frameMs = math.min(_frameMs, (1000 / (hz > 0 ? hz : 60)).floor().clamp(8, 16));
      final scale = frameMs / 16;
      return GlassAdaptiveScope(
        minQuality: GlassQuality.standard,
        frostStep: true,
        targetFrameMs: frameMs,
        warmupPremiumThresholdMs: 20 * scale,
        warmupStandardThresholdMs: 28 * scale,
        child: app,
      );
    },
  );
}
