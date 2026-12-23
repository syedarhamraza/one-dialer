import 'package:dialer/features/in_call/call_screen_widgets.dart';
import 'package:dialer/features/photo_crop/photo_crop_screen.dart';
import 'package:dialer/features/settings/call_background_screen.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/widgets/call_glass.dart';
import 'package:dialer/widgets/editor_chrome.dart';
import 'package:dialer/widgets/round_header_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'call_background_harness.dart';
import 'real_font.dart';

/// The page, its sheet, Move and scale and the preview fit every screen, language and text size:
/// nothing overflows and Apply can always be pressed.
void main() {
  setUpAll(loadRealFont);

  Future<void> walk(WidgetTester tester, Size size, String language, {double text = 1, bool contact = false}) async {
    final where = '$size $language text $text';
    final l10n = lookupAppLocalizations(Locale(language));
    final photo = (await tester.runAsync(landscape))!;
    final app = await BackgroundApp.start(tester);
    app
      ..picked = photo
      ..cropped = photo
      ..size(tester, size, screen: size.height < 500 && size.width < 500 ? const Size(412, 915) : null);
    await app.show(
      tester,
      contact
          ? const CallBackgroundScreen(scope: '7', name: 'Ayesha Test', number: '0300 7654321')
          : const CallBackgroundScreen(scope: 'all'),
      locale: Locale(language),
      text: text,
      direction: language == 'ar' ? TextDirection.rtl : TextDirection.ltr,
    );
    final screen = Offset.zero & size;

    /// Nothing threw, and the header's buttons and the tools are whole and on screen.
    void fits(String page, {bool scrolls = false}) {
      expect(tester.takeException(), isNull, reason: '$page, $where');
      for (final pill in find.byType(HeaderTextPill).hitTestable().evaluate()) {
        final rect = tester.getRect(find.byWidget(pill.widget));
        expect(screen.contains(rect.topLeft) && screen.contains(rect.bottomRight), isTrue, reason: '$page, $where');
      }
      final labels = [
        for (final p in tester.widgetList<HeaderTextPill>(find.byType(HeaderTextPill).hitTestable())) p.label,
      ];
      expect(labels, hasLength(2), reason: '$page, $where: $labels');
      for (final tool in find.byType(EditorTool).evaluate()) {
        final rect = tester.getRect(find.byWidget(tool.widget));
        expect(rect.left >= 0 && rect.right <= size.width, isTrue, reason: '$page, $where: $rect');
        // Short windows scroll the tools.
        if (size.height > 520 && size.width < size.height) {
          expect(rect.bottom <= size.height, isTrue, reason: '$page, $where: $rect');
        }
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.byWidget(tool.widget), matching: find.byType(RichText)).last,
        );
        expect(label.didExceedMaxLines, isFalse, reason: '$page, $where: ${label.text.toPlainText()}');
      }
      // The buttons sit in the middle, the same gap between them, and more at the sides.
      if (size.height > 520 && size.width < 500 && find.byType(EditorTool).evaluate().isNotEmpty) {
        final circles = [
          for (final tool in find.byType(EditorTool).evaluate())
            tester.getRect(find.descendant(of: find.byWidget(tool.widget), matching: find.byType(CallGlass))),
        ]..sort((a, b) => a.left.compareTo(b.left));
        final (left, right) = (circles.first.left, size.width - circles.last.right);
        expect(left, closeTo(right, .5), reason: '$page, $where');
        final gaps = [for (var i = 1; i < circles.length; i++) circles[i].left - circles[i - 1].right];
        for (final gap in gaps) {
          expect(gap, closeTo(gaps.first, .5), reason: '$page, $where: $gaps');
          expect(gap, inExclusiveRange(16, left), reason: '$page, $where: $gaps, $left at the sides');
        }
      }
    }

    Future<void> tool(String label) async {
      final target = find.widgetWithText(EditorTool, label);
      await tester.ensureVisible(target);
      await tester.pump();
      await tester.tap(target);
      await BackgroundApp.settle(tester, rounds: 2);
    }

    /// Opens the preview from the card's corner, where it covers nothing of the caller's, or from the tools.
    Future<void> preview() async {
      final corner = find.byTooltip(l10n.callBackgroundPreview);
      final among = find.widgetWithText(EditorTool, l10n.callBackgroundPreview);
      expect(corner.evaluate().length + among.evaluate().length, 1, reason: where);
      if (corner.evaluate().isEmpty) return tool(l10n.callBackgroundPreview);
      final button = find.ancestor(of: corner, matching: find.byType(IconButton));
      final touch = tester.getSize(button);
      expect(touch.shortestSide, greaterThanOrEqualTo(48), reason: where);
      final seen = Rect.fromCircle(center: tester.getCenter(button), radius: 20 * tester.getRect(button).width / 48);
      for (final header in find.byType(CallHeader).evaluate()) {
        final caller = tester.getRect(find.byWidget(header.widget));
        expect(seen.overlaps(caller), isFalse, reason: '$where: $seen over $caller');
      }
      await tester.tap(button);
      await BackgroundApp.settle(tester, rounds: 2);
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await BackgroundApp.settle(tester, rounds: 1);
    }

    final cards = contact ? 4 : 3;
    for (var card = 1; card <= cards; card++) {
      if (card > 1) await tester.tap(find.text(l10n.callBackgroundPosition(card - 1, cards)));
      await BackgroundApp.settle(tester);
      fits('card $card');
      if (card == cards - 2) {
        await tool(l10n.callBackgroundEffects);
        expect(tester.takeException(), isNull, reason: 'effects, $where');
        await back();
      }
    }
    await app.capture(tester, 'layout/${size.width.round()}x${size.height.round()}-$language-${text.round()}');
    await tester.tap(find.bySemanticsLabel(l10n.callBackgroundAddPhoto));
    await BackgroundApp.until(tester, () => find.byType(PhotoCropScreen).evaluate().isNotEmpty);
    await BackgroundApp.settle(tester);
    fits('move and scale');
    await app.capture(tester, 'layout/${size.width.round()}x${size.height.round()}-$language-${text.round()}-crop');
    await tester.tap(find.widgetWithText(HeaderTextPill, l10n.done));
    await BackgroundApp.until(tester, () => find.byType(PhotoCropScreen).evaluate().isEmpty);
    fits('your photo');
    await tool(l10n.callBackgroundEffects);
    expect(tester.takeException(), isNull, reason: 'photo effects, $where');
    await back();
    await preview();
    expect(tester.takeException(), isNull, reason: 'preview, $where');
    await tester.tap(find.text(l10n.previewOnCall));
    await BackgroundApp.settle(tester, rounds: 1);
    expect(tester.takeException(), isNull, reason: 'preview on a call, $where');
    await tester.tap(find.byTooltip(l10n.callScreenEffects));
    await BackgroundApp.settle(tester, rounds: 1);
    expect(tester.takeException(), isNull, reason: 'preview effects, $where');
    await app.capture(tester, 'layout/${size.width.round()}x${size.height.round()}-$language-${text.round()}-preview');
    await back();
    await back();
    await tester.pumpWidget(const SizedBox());
  }

  // The sizes `in_call_screen_test` uses, then a split screen, a narrow one and a foldable's inside.
  for (final (width, height) in const [
    (320.0, 640.0), (360.0, 780.0), (384.0, 854.0), (393.0, 873.0), (412.0, 915.0), //
    (420.0, 933.0), (448.0, 998.0), (480.0, 1040.0), (800.0, 1280.0), (780.0, 360.0), //
    (412.0, 440.0), (300.0, 780.0), (673.0, 841.0),
  ]) {
    testWidgets('size ${width.round()}x${height.round()}', (tester) async {
      await walk(tester, Size(width, height), 'en');
      await walk(tester, Size(width, height), 'de', text: 2, contact: true);
    });
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('language ${locale.languageCode}', (tester) async {
      await walk(tester, const Size(360, 780), locale.languageCode);
      await walk(tester, const Size(320, 640), locale.languageCode, text: 2, contact: true);
    });
  }
}
