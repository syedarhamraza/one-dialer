import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../core/crash_reporting.dart';
import '../../core/haptics/haptics.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../../core/telecom/telecom_bridge.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/call_glass.dart';
import '../../widgets/editor_chrome.dart';
import '../../widgets/editor_glyphs.dart';
import '../../widgets/pick_ring.dart';
import '../../widgets/one_ui_toast.dart';
import '../in_call/call_background.dart';
import '../in_call/call_pictures.dart';
import '../in_call/call_sample.dart';
import '../photo_crop/crop_math.dart';
import '../photo_crop/photo_crop_screen.dart';
import 'call_effects_sheet.dart';
import 'call_preview_screen.dart';

/// Call background, for one contact ([scope] is their id) or every call (`all`), as ColorOS 17's
/// wallpaper editor: three little call screens side by side (Gradient, Contact photo, Your photo),
/// the middle one being the choice, over round tools. Nothing is saved before Apply. Always dark,
/// in light mode too, like Move and scale.
class CallBackgroundScreen extends StatefulWidget {
  const CallBackgroundScreen({super.key, required this.scope, this.name, this.number});

  static const all = 'all';
  final String scope;

  /// The contact's, as their calls show them.
  final String? name, number;

  static Route<void> route({String scope = all, String? name, String? number}) => MaterialPageRoute<void>(
    settings: const RouteSettings(name: 'call_background'),
    builder: (_) => CallBackgroundScreen(scope: scope, name: name, number: number),
  );

  static String kindLabel(AppLocalizations l10n, BackgroundKind kind) => switch (kind) {
    BackgroundKind.gradient => l10n.callBackgroundGradient,
    BackgroundKind.contactPhoto => l10n.callBackgroundContactPhoto,
    BackgroundKind.photo => l10n.callBackgroundYourPhoto,
  };

  /// The row value for a saved background; a [contact] without one follows all calls.
  static String label(AppLocalizations l10n, CallBackground? background, {bool contact = false}) {
    if (background == null && contact) return l10n.callBackgroundSameAsAll;
    final shown = background ?? const CallBackground.gradient();
    return shown.kind == BackgroundKind.gradient ? shown.pattern.label(l10n) : kindLabel(l10n, shown.kind);
  }

  @override
  State<CallBackgroundScreen> createState() => _CallBackgroundScreenState();
}

class _CallBackgroundScreenState extends State<CallBackgroundScreen> {
  final _backgrounds = CallBackgrounds.instance;

  /// The made-up caller's photo, which also fills Your photo until one is picked.
  static const _sample = AssetImage('assets/images/sample_caller.jpg');

  /// The cards in order. Null, first on a contact's page, is the same as all calls.
  late final List<BackgroundKind?> _cards = [if (!_all) null, ...BackgroundKind.values];

  // What Apply would save: each card's background, which card is in the middle, and the answer style.
  CallBackground _gradient = const CallBackground.gradient();
  CallBackground _contactPhoto = const CallBackground.contactPhoto();

  /// Your photo's; null before one is picked. While [_framed] isn't saved its file means nothing.
  CallBackground? _photo;
  FramedPhoto? _framed;
  int _index = 0;
  String _answerStyle = DialerPrefs.instance.answerStyle.value;

  /// Same as all calls means their answer buttons too.
  String _buttonsOf(BackgroundKind? kind) => kind == null ? DialerPrefs.instance.answerStyle.value : _answerStyle;

  SampleCaller? _caller;
  List<Color>? _tones;

  /// The picked photo being made smaller to keep: Apply waits for it.
  Future<void>? _reducing;
  bool _picking = false, _applying = false;

  PageController? _pages;

  /// Where the middle card is on the page, which Preview grows out of.
  Rect _middle = Rect.zero;

  /// Each card's caller's lines, for the note under them.
  late final _links = [for (final _ in _cards) LayerLink()];

  /// Each card's call screen, and what it shows: building one takes longer than a frame, so a swipe
  /// must not.
  final _scenes = <int, (Object, Widget)>{};

  bool get _all => widget.scope == CallBackgroundScreen.all;
  BackgroundKind? get _kind => _cards[_index];

  /// The middle card's; null for Your photo without a photo.
  CallBackground? get _chosen => _of(_kind);

  CallBackground? _of(BackgroundKind? kind) => switch (kind) {
    null => _backgrounds.stored(CallBackgroundScreen.all) ?? const CallBackground.gradient(),
    BackgroundKind.gradient => _gradient,
    BackgroundKind.contactPhoto => _contactPhoto,
    BackgroundKind.photo => _photo,
  };

  @override
  void initState() {
    super.initState();
    reportStep('call_background');
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    final l10n = context.l10n;
    await Future.wait([
      _backgrounds.load(CallBackgroundScreen.all),
      if (!_all) ...[
        _backgrounds.load(widget.scope),
        _backgrounds.loadPhoto(widget.scope),
        _backgrounds.loadTones(widget.scope),
      ],
    ]);
    final SampleCaller caller;
    List<Color>? tones;
    if (_all) {
      final photo = Uint8List.sublistView(await rootBundle.load(_sample.assetName));
      caller = SampleCaller.madeUp(l10n, photo);
      tones = await CallBackgrounds.tonesOf(photo);
    } else {
      caller = SampleCaller(name: widget.name ?? '', number: widget.number, photo: _backgrounds.photo(widget.scope));
      tones = _backgrounds.tones(widget.scope);
    }
    if (!mounted) return;
    setState(() {
      _caller = caller;
      _tones = tones;
      _answerStyle = _backgrounds.buttons(widget.scope) ?? _answerStyle;
      _show(_backgrounds.stored(widget.scope));
    });
  }

  /// Puts [own] in the middle, the other cards as they'd be picked. Without one, all calls' choice
  /// is in the middle, and where picking their own starts.
  void _show(CallBackground? own) {
    final shown = own ?? _backgrounds.stored(CallBackgroundScreen.all) ?? const CallBackground.gradient();
    _photo = _backgrounds.kept(widget.scope);
    switch (shown.kind) {
      case BackgroundKind.gradient:
        _gradient = shown;
      case BackgroundKind.contactPhoto:
        _contactPhoto = shown;
      case BackgroundKind.photo:
        // A photo they had before stays theirs.
        _photo = own ?? _photo ?? shown;
    }
    _index = own == null && !_all ? 0 : _cards.indexOf(shown.kind);
  }

  @override
  void dispose() {
    _pages?.dispose();
    // Up to a screen each; the app draws them again when needed.
    CallPictures.instance.clear();
    super.dispose();
  }

  CallLook _lookOf(CallBackground background, {bool saved = false}) => callLook(
    own: background,
    callerPhoto: switch (_caller?.photo) {
      final photo? => MemoryImage(photo),
      null => null,
    },
    tones: _tones,
    seed: _caller?.seed,
    open: (file) => _framed == null || saved ? _backgrounds.open(file) : MemoryImage(_framed!.jpeg),
  );

  /// Your photo's file is this page's, not the one all calls use.
  bool get _ownPhoto => _photo?.file?.startsWith('${widget.scope}-') ?? true;

  bool _fills(CallBackground? background) =>
      background?.kind == BackgroundKind.contactPhoto && background!.blur == 0 && _caller?.photo != null;

  /// A change to the middle card.
  void _change(CallBackground background) => setState(() {
    switch (background.kind) {
      case BackgroundKind.gradient:
        _gradient = background;
      case BackgroundKind.contactPhoto:
        _contactPhoto = background;
      case BackgroundKind.photo:
        _photo = background;
    }
  });

  bool get _onTop => mounted && (ModalRoute.of(context)?.isCurrent ?? true);

  // --- Tools -------------------------------------------------------------------

  String _styleName(AppLocalizations l10n) => _answerStyle == 'one' ? l10n.oneButton : l10n.twoButtons;

  void _toggleButtons() {
    Haptics.tap();
    setState(() => _answerStyle = _answerStyle == 'one' ? 'two' : 'one');
    // The card shows it; TalkBack has to say it.
    SemanticsService.sendAnnouncement(View.of(context), _styleName(context.l10n), Directionality.of(context));
  }

  /// Says what's missing when the middle card has no photo to work on.
  bool _hasPhoto({bool contact = false}) {
    final l10n = context.l10n;
    if (_chosen == null) {
      OneUIToast.show(context, l10n.callBackgroundAddPhotoFirst);
      return false;
    }
    if (contact && _kind == BackgroundKind.contactPhoto && _caller?.photo == null) {
      OneUIToast.show(context, l10n.callBackgroundNoContactPhoto, long: true);
      return false;
    }
    return true;
  }

  Future<void> _effects() async {
    if (_caller == null || !_onTop || !_hasPhoto(contact: true)) return;
    Haptics.tap();
    await showCallEffects(context, background: _chosen!, lookOf: _lookOf, onChanged: _change);
  }

  /// Grows the middle card to the whole screen.
  void _preview() {
    if (_caller == null || !_onTop || _applying || !_hasPhoto()) return;
    Haptics.tap();
    _previewOf(
      context,
      _lookOf(_chosen!, saved: _kind == null),
      _middle,
      EditorFrame.cornerOf(_middle.width),
      fills: _fills(_chosen),
      // All calls' is changed on their own page.
      onTint: _kind == null ? null : (tint) => _change(_chosen!.copyWith(tint: tint)),
    );
  }

  Future<void> _previewOf(
    BuildContext context,
    CallLook look,
    Rect card,
    double corner, {
    bool fills = false,
    ValueChanged<ButtonTint>? onTint,
  }) async {
    // Read first: it grows as one picture. A card's is there already.
    await CallPictures.instance.load(look);
    if (!context.mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    await CallPreviewScreen.open(
      context,
      CallPreviewScreen(
        look: look,
        caller: _caller!,
        photoFills: fills,
        answerStyle: _buttonsOf(_kind),
        onTint: onTint,
      ),
      card: card,
      corner: corner,
    );
  }

  // --- Your photo --------------------------------------------------------------

  Future<void> _pick() async {
    if (_picking || _applying || !_onTop) return;
    _picking = true;
    Haptics.tap();
    try {
      reportStep('call_bg_pick');
      final picked = await TelecomBridge.instance.pickPhoto();
      if (picked != null && mounted) await _frame(picked, picked: true);
    } on PlatformException catch (error, stack) {
      // No picker on this phone, or a photo it can't read: the background stays as it was.
      reportFailure('call_bg_pick', error, stack);
      if (mounted) OneUIToast.show(context, context.l10n.photoUseFailed);
    } finally {
      _picking = false;
    }
  }

  Future<void> _resize() async {
    final photo = _photo;
    if (photo == null || _picking || _applying || !_onTop) return;
    _picking = true;
    Haptics.tap();
    try {
      await _reducing;
      // Not saved yet, its own copy; else the whole photo as it was picked, or what's left of it.
      final (bytes, whole) = switch (_framed?.original) {
        final original? => (original, true),
        null => await _backgrounds.original(photo).then((saved) => (saved.bytes, saved.whole)),
      };
      if (mounted) await _frame(bytes, start: whole ? _framed?.framing ?? photo.framing : null, whole: whole);
    } on FileSystemException catch (error, stack) {
      reportFailure('call_bg_original', error, stack);
      if (mounted) OneUIToast.show(context, context.l10n.photoUseFailed);
    } finally {
      _picking = false;
    }
  }

  /// Move and scale for [photo], then puts the framed part on the card.
  Future<void> _frame(Uint8List photo, {CropFraming? start, bool picked = false, bool whole = true}) async {
    // In the phone's own shape, so what's framed is what fills the call screen.
    final screen = CallMiniature.screenOf(context);
    final effects = _photo ?? const CallBackground.photo('');
    final cut = await Navigator.of(context).push<CroppedPhoto>(
      MaterialPageRoute(
        builder: (_) => PhotoCropScreen(
          photo: photo,
          aspect: screen.aspectRatio,
          max: math.max(1440, View.of(context).display.size.longestSide.round()),
          start: start,
          over: CallMiniature(
            child: CallScene(look: null, caller: _caller!, answerStyle: _answerStyle, still: true),
          ),
          onPreview: (context, jpeg, frame, corner) => _previewOf(
            context,
            CallLook(
              _lookOf(effects).gradient,
              photo: MemoryImage(jpeg),
              blur: effects.blur,
              style: effects.style,
              tint: effects.tint,
            ),
            frame,
            corner,
          ),
        ),
      ),
    );
    if (cut == null || !mounted) return;
    setState(() {
      _photo = effects;
      // One saved before whole photos were kept: what it was cut to is all there is, so that's kept.
      final original = picked || !whole ? photo : _framed?.original;
      _framed = FramedPhoto(cut.jpeg, cut.framing, original: original);
    });
    if (picked) _reducing = _reduce(photo);
  }

  /// Keeps the picked photo no larger than zooming back out needs.
  Future<void> _reduce(Uint8List photo) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(photo);
      final header = await ui.ImageDescriptor.encoded(buffer);
      final (width, height) = (header.width, header.height);
      header.dispose();
      buffer.dispose();
      final size = keptPhotoSize(width, height);
      if (size.width >= width) return;
      final smaller = await TelecomBridge.instance.cropPhoto(
        photo,
        crop: const Rect.fromLTRB(0, 0, 1, 1),
        turns: 0,
        width: size.width,
        height: size.height,
      );
      final framed = _framed;
      if (smaller == null || framed == null || !identical(framed.original, photo)) return;
      _framed = FramedPhoto(framed.jpeg, framed.framing, original: smaller);
    } on Exception catch (error, stack) {
      reportFailure('call_bg_reduce', error, stack); // the photo is kept as it was picked
    }
  }

  // --- Cancel and Apply --------------------------------------------------------

  Future<void> _apply() async {
    if (_applying || _picking || !_onTop || !_hasPhoto()) return;
    setState(() => _applying = true);
    reportStep('call_bg_apply');
    final l10n = context.l10n;
    // All calls' photo becomes a contact's own only when it's what they chose.
    final own = _framed != null || _kind == BackgroundKind.photo || _ownPhoto;
    try {
      await _reducing;
      await _backgrounds.save(
        widget.scope,
        _kind == null ? null : _chosen,
        photo: own ? _photo : _backgrounds.kept(widget.scope),
        framed: own ? _framed : null,
      );
      final changed = _buttonsOf(_kind) != DialerPrefs.instance.answerStyle.value;
      if (!_all) {
        await _backgrounds.saveButtons(widget.scope, changed ? _answerStyle : null);
      } else if (changed) {
        await DialerPrefs.instance.setAnswerStyle(_answerStyle);
      }
      Haptics.confirm();
      if (mounted && _onTop) Navigator.of(context).pop();
    } catch (error, stack) {
      reportFailure('call_bg_save', error, stack);
      if (!mounted) return;
      setState(() => _applying = false);
      OneUIToast.show(context, l10n.callBackgroundSaveFailed);
    }
  }

  // --- Page --------------------------------------------------------------------

  void _goTo(int index) {
    final pages = _pages;
    if (pages == null || !pages.hasClients || _applying) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(index);
    } else {
      pages.animateToPage(index, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    }
  }

  /// The pager for cards [share] of the page wide: a new one when the window changes shape.
  PageController _pager(double share) {
    final old = _pages;
    if (old != null && (old.viewportFraction - share).abs() < .002) return old;
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    return _pages = PageController(initialPage: _index, viewportFraction: share);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Theme(
      data: OneUITheme.darkTheme,
      child: AnnotatedRegion(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Semantics(
            namesRoute: true,
            scopesRoute: true,
            explicitChildNodes: true,
            label: l10n.callBackground,
            child: LayoutBuilder(
              builder: (context, box) {
                final room = EditorChrome.room(context, box.biggest);
                final aspect = CallMiniature.screenOf(context).aspectRatio;
                // The neighbours peek in at the sides.
                final width = math.min(room.height * aspect, room.width * .71);
                final corner = _cornerFits(context, width);
                _middle = Rect.fromCenter(center: room.center, width: width, height: width / aspect);
                return Stack(
                  children: [
                    if (_caller != null) _pageView(room, _middle.size, corner),
                    Positioned.fill(
                      child: EditorChrome(
                        cancel: l10n.cancel,
                        onCancel: () => Navigator.of(context).maybePop(),
                        done: l10n.callBackgroundApply,
                        onDone: _caller == null || _applying ? null : _apply,
                        title: _title(l10n),
                        tools: _tools(l10n, preview: !corner),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  static String _nameOf(AppLocalizations l10n, BackgroundKind? kind) =>
      kind == null ? l10n.callBackgroundSameAsAll : CallBackgroundScreen.kindLabel(l10n, kind);

  /// The middle card's name, which also moves on to the next one: for those who can't swipe.
  Widget _title(AppLocalizations l10n) {
    final name = _nameOf(l10n, _kind);
    final place = l10n.callBackgroundPosition(_index + 1, _cards.length);
    void next() => _goTo((_index + 1) % _cards.length);
    return Semantics(
      container: true,
      button: true,
      liveRegion: true,
      label: '$name, $place',
      onTapHint: l10n.callBackgroundNext,
      onTap: next,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: next,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(child: EditorTitle(name, subtitle: place)),
        ),
      ),
    );
  }

  List<EditorTool> _tools(AppLocalizations l10n, {required bool preview}) => [
    EditorTool(
      icon: _PhotoGlyph(
        switch (_photo) {
          final photo? => _lookOf(photo).photo,
          null => null,
        },
        // A saved photo is just there: another button once everything's read.
        key: ValueKey(_caller == null),
      ),
      label: _photo == null ? l10n.callBackgroundAddPhoto : l10n.callBackgroundChangePhoto,
      shown: _kind == BackgroundKind.photo,
      onTap: _pick,
    ),
    EditorTool(
      icon: const EditorGlyph(EditorIcon.resize),
      label: l10n.callBackgroundResize,
      shown: _kind == BackgroundKind.photo && _photo != null,
      onTap: _resize,
    ),
    EditorTool(
      icon: EditorGlyph(_answerStyle == 'one' ? EditorIcon.oneButton : EditorIcon.twoButtons),
      label: l10n.callBackgroundButtons,
      value: _styleName(l10n),
      shown: _kind != null,
      onTap: _toggleButtons,
    ),
    EditorTool(
      icon: const EditorGlyph(EditorIcon.effects),
      label: l10n.callBackgroundEffects,
      shown: _kind != null,
      onTap: _effects,
    ),
    EditorTool(
      icon: const EditorGlyph(EditorIcon.preview),
      label: l10n.callBackgroundPreview,
      shown: preview && _chosen != null,
      onTap: _preview,
    ),
  ];

  /// Whether Preview fits in the corner of a card this wide without covering the caller. It doesn't
  /// on a foldable's inside or a short window's small cards; there it's one of the tools.
  static bool _cornerFits(BuildContext context, double width) {
    final screen = CallMiniature.screenOf(context);
    final padding = CallMiniature.paddingOf(context);
    // The call screen's own gap above the caller (`in_call_screen.dart`).
    final gap = screen.height - padding.vertical < 700 ? 24 : 78;
    return (padding.top + gap) * width / screen.width >= 60;
  }

  static const _gap = 22.0;

  Widget _pageView(Rect room, Size card, bool corner) {
    final share = ((card.width + _gap) / room.width).clamp(.05, 1.0);
    return Positioned.fromRect(
      rect: room,
      child: PageView.builder(
        key: ValueKey(share),
        controller: _pager(share),
        allowImplicitScrolling: true,
        physics: _applying ? const NeverScrollableScrollPhysics() : null,
        itemCount: _cards.length,
        onPageChanged: (index) {
          if (index == _index) return;
          Haptics.select();
          setState(() => _index = index);
        },
        itemBuilder: (context, index) => Center(
          child: SizedBox.fromSize(
            key: ValueKey('card $index'),
            size: card,
            child: _card(context, index, card.width, corner),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, int index, double width, bool corner) {
    final l10n = context.l10n;
    final kind = _cards[index];
    final middle = index == _index;
    final previews = corner && middle && _chosen != null;
    void choose() => middle ? _preview() : _goTo(index);
    final scene = Semantics(
      container: true,
      button: true,
      selected: middle,
      label: _nameOf(l10n, kind),
      onTapHint: middle ? l10n.callBackgroundPreview : null,
      onTap: choose,
      child: GestureDetector(
        excludeFromSemantics: true,
        onTap: choose,
        child: EditorFrame(corner: EditorFrame.cornerOf(width), child: _scene(index)),
      ),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: scene),
        if (_noPhoto(kind)) Positioned(left: 0, top: 0, child: _noPhotoNote(l10n, _links[index])),
        // On the right in every language: the call screen isn't mirrored.
        Positioned(
          right: 10,
          top: 10,
          child: IgnorePointer(
            ignoring: !previews,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
              child: previews
                  ? IconButton(
                      tooltip: l10n.callBackgroundPreview,
                      onPressed: _preview,
                      // 40 dp to see, 48 to touch.
                      style: IconButton.styleFrom(
                        foregroundColor: Colors.white,
                        fixedSize: const Size.square(40),
                        minimumSize: const Size.square(40),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.padded,
                        visualDensity: VisualDensity.standard,
                      ),
                      icon: ExcludeSemantics(
                        child: CallGlass(
                          blur: false,
                          under: const Color(0xB3161618),
                          // Again inside the glass, whose press would take the tap.
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _preview,
                            child: const SizedBox.square(
                              dimension: 40,
                              child: Center(child: EditorGlyph(EditorIcon.preview, size: 22)),
                            ),
                          ),
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ],
    );
  }

  /// The call screen on card [index], the same widget for as long as it shows the same.
  Widget _scene(int index) {
    final background = _of(_cards[index]);
    final look = background == null
        ? CallLook(_lookOf(const CallBackground.gradient()).gradient, photo: _sample)
        : _lookOf(background, saved: _cards[index] == null);
    final fills = _fills(background);
    final buttons = _buttonsOf(_cards[index]);
    final shows = (look, _caller, fills, buttons);
    if (_scenes[index] case (final shown, final scene) when shown == shows) return scene;
    final scene = CallMiniature(
      child: CallScene(
        look: look,
        caller: _caller!,
        photoFills: fills,
        answerStyle: buttons,
        still: true,
        link: _noPhoto(_cards[index]) ? _links[index] : null,
      ),
    );
    _scenes[index] = (shows, scene);
    return scene;
  }

  bool _noPhoto(BackgroundKind? kind) => _of(kind)?.kind == BackgroundKind.contactPhoto && _caller?.photo == null;

  /// Why there's no contact photo to see, under the caller's lines wherever they end. In the call
  /// screen's own measure: it's drawn as small as the card.
  Widget _noPhotoNote(AppLocalizations l10n, LayerLink link) => CompositedTransformFollower(
    link: link,
    showWhenUnlinked: false,
    targetAnchor: Alignment.bottomCenter,
    followerAnchor: Alignment.topCenter,
    offset: const Offset(0, 20),
    child: IgnorePointer(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: CallMiniature.screenOf(context).width - 2 * 24),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: const Color(0x1FFFFFFF),
            shape: SquircleBorder(borderRadius: BorderRadius.circular(22)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Text(
              l10n.callBackgroundNoContactPhoto,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.white,
                shadows: [Shadow(color: Color(0x99000000), blurRadius: 8)],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Add or Change photo: a picture's icon, or the [photo] small under a +, in a ring. A new photo
/// fills the button before the ring forms.
class _PhotoGlyph extends StatefulWidget {
  const _PhotoGlyph(this.photo, {super.key});
  final ImageProvider? photo;

  @override
  State<_PhotoGlyph> createState() => _PhotoGlyphState();
}

class _PhotoGlyphState extends State<_PhotoGlyph> with SingleTickerProviderStateMixin {
  // ColorOS's own timing: the photo is there in 30 ms, waits 40, then the ring takes 150.
  late final _drawn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 70) + PickRing.duration,
    value: 1,
  );
  static const _fills = Interval(0, 30 / 220), _rings = Interval(70 / 220, 1, curve: PickRing.curve);

  /// What shows, and what it's filling over.
  late ImageProvider? _photo = widget.photo;
  ImageProvider? _before;

  @override
  void didUpdateWidget(_PhotoGlyph old) {
    super.didUpdateWidget(old);
    if (old.photo != widget.photo) unawaited(_take(widget.photo));
  }

  @override
  void dispose() {
    _drawn.dispose();
    super.dispose();
  }

  ImageProvider _small(ImageProvider photo) =>
      ResizeImage(photo, width: (EditorTool.size * MediaQuery.devicePixelRatioOf(context)).ceil());

  Future<void> _take(ImageProvider? photo) async {
    final above = ModalRoute.of(context)?.secondaryAnimation;
    if (photo != null) await precacheImage(_small(photo), context, onError: (_, _) {});
    // Move and scale is still closing over it.
    if (above != null && !above.isDismissed) {
      final closed = Completer<void>();
      void check(AnimationStatus status) {
        if (!status.isDismissed) return;
        above.removeStatusListener(check);
        closed.complete();
      }

      above.addStatusListener(check);
      await closed.future;
    }
    if (!mounted || photo != widget.photo) return;
    setState(() {
      _before = _photo;
      _photo = photo;
    });
    unawaited(_drawn.forward(from: MediaQuery.disableAnimationsOf(context) ? 1 : 0));
  }

  Widget _face(ImageProvider? photo, double ring) => photo == null
      ? const Center(child: EditorGlyph(EditorIcon.photo))
      : PickRing(
          ring,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image(
                image: _small(photo),
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
              Opacity(
                opacity: ring,
                child: const DecoratedBox(
                  // Darker behind the +, so it shows on a white photo.
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      colors: [Color(0x8C000000), Color(0x80000000), Color(0x00000000)],
                      stops: [0, .4, 1],
                    ),
                  ),
                  child: Icon(Icons.add_rounded, size: 26, color: Colors.white),
                ),
              ),
            ],
          ),
        );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _drawn,
    builder: (context, _) => Stack(
      fit: StackFit.expand,
      children: [
        if (_drawn.value < 1) _face(_before, 1),
        Opacity(
          key: const ValueKey('now'),
          opacity: _fills.transform(_drawn.value),
          child: _face(_photo, _rings.transform(_drawn.value)),
        ),
      ],
    ),
  );
}
