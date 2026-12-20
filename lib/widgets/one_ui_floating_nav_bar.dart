import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/one_ui_theme.dart';
import 'call_glass.dart';
import 'call_glyph.dart';
import 'liquid_body.dart';
import 'one_ui_morph_switcher.dart';

class OneUINavItem {
  final IconData activeIcon;
  final IconData inactiveIcon;
  final String label;

  const OneUINavItem({required this.activeIcon, required this.inactiveIcon, required this.label});
}

class OneUIFloatingNavBar extends StatefulWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<OneUINavItem> items;

  /// A tab's bottom actions (e.g. selection mode's Share | Delete | More). While
  /// set, the same glass bar reshapes around them instead of a second bar
  /// replacing this one; clearing it morphs back to the tabs.
  final Widget? dockedContent;

  /// A round action beside the bar (the dialpad or create-contact button); the bar
  /// and it centre together as one group.
  final Widget? trailing;

  /// A round action on the bar's other side (return to call), popping out the same way.
  final Widget? leading;

  const OneUIFloatingNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.items,
    this.dockedContent,
    this.trailing,
    this.leading,
  });

  /// Matches `kFloatingNavBarHeight` (lib/app/layout.dart).
  static const double _barHeight = 58;

  @override
  State<OneUIFloatingNavBar> createState() => _OneUIFloatingNavBarState();
}

class _OneUIFloatingNavBarState extends State<OneUIFloatingNavBar> {
  /// Room for the trailing action (as wide as the bar is tall) plus its gap.
  static const double _slot = OneUIFloatingNavBar._barHeight + 10;

  /// Pointers down on the liquid tab bar.
  final _barPointers = <int>{};

  /// Bumped to rebuild the liquid tab bar from [OneUIFloatingNavBar.currentIndex].
  int _tabBarEpoch = 0;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onGlobalPointer);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onGlobalPointer);
    super.dispose();
  }

  /// A touch elsewhere while the liquid bar is held makes GlassTabBar drop the drag and snap its
  /// indicator to the nearest tab without reporting it, so it can sit on a tab that isn't
  /// selected (holding the bar and scrolling with another finger). Rebuild it from ours then.
  // shortcut: works around liquid_glass_widgets' _handleGlobalPointer; drop once it reconciles itself.
  void _onGlobalPointer(PointerEvent event) {
    if (event is! PointerDownEvent || _barPointers.isEmpty || _barPointers.contains(event.pointer)) return;
    _barPointers.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _tabBarEpoch++);
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final docked = widget.dockedContent;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Align(
          alignment: Alignment.bottomCenter,
          // Equal slots either side keep the bar centred on screen. Both actions paint first, under the
          // bar they slide out from (and under the liquid bar's indicator when it stretches past it).
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: _slot,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AnimatedSwitcher(
                    duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 550),
                    reverseDuration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
                    switchInCurve: const _SpringCurve(),
                    switchOutCurve: Curves.easeOutCubic,
                    transitionBuilder: (child, animation) => _pop(child, animation, from: 1),
                    child: widget.leading ?? const SizedBox.shrink(),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: _slot,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: AnimatedSwitcher(
                    duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 550),
                    reverseDuration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
                    switchInCurve: const _SpringCurve(),
                    switchOutCurve: Curves.easeOutCubic,
                    transitionBuilder: (child, animation) => _pop(child, animation, from: -1),
                    child: widget.trailing ?? const SizedBox.shrink(),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: _slot),
                child: RepaintBoundary(
                  child: ListenableBuilder(
                    listenable: OneUIEffectsController.instance,
                    builder: (context, _) => OneUIEffectsController.instance.isLiquid
                        ? _liquidPill(docked, reduceMotion)
                        : _pill(docked, reduceMotion),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pill(Widget? docked, bool reduceMotion) {
    // Styled and pressed exactly like the connected call screen's controls.
    return CallGlass(
      radius: OneUIFloatingNavBar._barHeight / 2,
      child: SizedBox(
        height: OneUIFloatingNavBar._barHeight,
        // One bar that stretches between the tabs and a tab's docked actions,
        // fading through its content (see OneUIMorphSwitcher).
        child: OneUIMorphSwitcher(
          child: docked != null
              ? KeyedSubtree(key: const ValueKey('docked'), child: docked)
              : KeyedSubtree(key: const ValueKey('tabs'), child: _buildTabs(context, reduceMotion)),
        ),
      ),
    );
  }

  /// Settings › Nav bar style › Liquid glass: the glass package's tab bar. A tab's docked
  /// actions get a glass pill of the same material; one slides down as the other rises
  /// (GlassTabBar can't host other content, so it can't stretch into them).
  Widget _liquidPill(Widget? docked, bool reduceMotion) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final settings = dark ? LiquidGlassSettings.ios27Dark : LiquidGlassSettings.ios27Light;
    final quality = liquidQuality();
    final palette = context.palette;
    final items = widget.items;
    final duration = reduceMotion ? Duration.zero : const Duration(milliseconds: 350);
    return AnimatedSize(
      duration: duration,
      curve: const _SpringCurve(),
      child: AnimatedSwitcher(
        duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 550),
        reverseDuration: reduceMotion ? Duration.zero : const Duration(milliseconds: 260),
        switchInCurve: const _SpringCurve(),
        switchOutCurve: Curves.easeInCubic,
        // The leaving pill drops below the screen while the new one rises into place.
        transitionBuilder: (child, animation) => SlideTransition(
          position: Tween(begin: const Offset(0, 1.6), end: Offset.zero).animate(animation),
          child: child,
        ),
        child: docked != null
            ? KeyedSubtree(
                key: const ValueKey('docked'),
                // The glass package's button, as the app's other liquid controls: pressing an action
                // presses the bar, as the Edge glow bar does (the actions' own ripple doesn't show on it).
                child: liquidButton(
                  context,
                  radius: OneUIFloatingNavBar._barHeight / 2,
                  child: SizedBox(height: OneUIFloatingNavBar._barHeight, child: docked),
                ),
              )
            : SizedBox(
                key: const ValueKey('tabs'),
                // Tabs about as wide as the glass package's own (a long label still fits).
                width: items.length * 84,
                child: glassPixelRatio(
                  context,
                  Listener(
                    onPointerDown: (e) => _barPointers.add(e.pointer),
                    onPointerUp: (e) => _barPointers.remove(e.pointer),
                    onPointerCancel: (e) => _barPointers.remove(e.pointer),
                    child: GlassTabBar.bottom(
                      key: ValueKey(_tabBarEpoch),
                      tabs: [
                        for (final item in items)
                          GlassTab(
                            icon: CallGlyph(item.inactiveIcon),
                            activeIcon: CallGlyph(item.activeIcon),
                            label: item.label,
                          ),
                      ],
                      selectedIndex: widget.currentIndex,
                      onTabSelected: widget.onTap,
                      barHeight: OneUIFloatingNavBar._barHeight,
                      horizontalPadding: 0,
                      verticalPadding: 0,
                      settings: settings,
                      quality: quality,
                      // Room above and below inside the selection pill (the bar's 58 less the package's
                      // 4 inset): a smaller icon, the Edge glow bar's 2 gap and a tight label line.
                      iconSize: 24,
                      iconLabelSpacing: 2,
                      labelFontSize: 12,
                      selectedLabelStyle: const TextStyle(height: 1.1),
                      unselectedLabelStyle: const TextStyle(height: 1.1),
                      selectedIconColor: palette.textPrimary,
                      selectedLabelColor: palette.textPrimary,
                      unselectedIconColor: palette.textSecondary,
                      unselectedLabelColor: palette.textSecondary,
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  /// ColorOS-style pop: the action grows out from behind the bar's edge on a spring
  /// that overshoots once and settles; leaving shrinks it back under the bar.
  /// [from] is the side the bar is on: -1 for the trailing action, 1 for the leading one.
  static Widget _pop(Widget child, Animation<double> animation, {required double from}) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final v = animation.value;
        return Transform.translate(
          offset: Offset(from * _slot * 0.6 * (1 - v), 0),
          child: Transform.scale(scale: (0.3 + 0.7 * v).clamp(0.0, 1.2), child: child),
        );
      },
    );
  }

  // Flat take on the reference: no selected capsule, the tab shows as a filled white
  // icon and label, the others as grey outlines.
  Widget _buildTabs(BuildContext context, bool reduceMotion) {
    final items = widget.items;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: List.generate(items.length, (index) {
          final item = items[index];
          final isSelected = index == widget.currentIndex;
          final color = isSelected ? context.palette.textPrimary : context.palette.textSecondary;
          final duration = reduceMotion ? Duration.zero : const Duration(milliseconds: 220);
          // Each tab is as wide as its label (with a minimum), so the bar fits its tabs.
          return ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 72),
            child: Semantics(
              selected: isSelected,
              button: true,
              label: item.label,
              excludeSemantics: true,
              child: GestureDetector(
                onTap: () => widget.onTap(index),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Cross-fades the outline and filled icons instead of swapping them.
                      AnimatedSwitcher(
                        duration: duration,
                        child: CallGlyph(
                          isSelected ? item.activeIcon : item.inactiveIcon,
                          key: ValueKey(isSelected),
                          size: 28,
                          color: color,
                        ),
                      ),
                      const SizedBox(height: 2),
                      AnimatedDefaultTextStyle(
                        duration: duration,
                        // Replaces the inherited style, so it carries the theme's font itself.
                        style: TextStyle(
                          fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                          fontFamilyFallback: DefaultTextStyle.of(context).style.fontFamilyFallback,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          color: color,
                        ),
                        child: Text(item.label, maxLines: 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// A gentle under-damped spring (one soft overshoot) as a curve over the switch's duration.
class _SpringCurve extends Curve {
  const _SpringCurve();

  static final _spring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 160, ratio: 0.65),
    0,
    1,
    0,
  );

  @override
  double transformInternal(double t) => _spring.x(t * 0.55);
}
