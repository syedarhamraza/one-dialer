import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dialer/app/layout.dart';
import 'package:dialer/core/contacts/contacts_repository.dart';
import 'package:dialer/core/prefs/dialer_prefs.dart';
import 'package:dialer/features/in_call/call_background.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Whether the previews are drawn into `build/call-previews/` (any PREVIEW_FONT: the real font is
/// always loaded).
const drawPreviews = String.fromEnvironment('PREVIEW_FONT') != '';

/// A picture's file, painted by [paint].
Future<Uint8List> picture(int width, int height, void Function(Canvas canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final image = await recorder.endRecording().toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

/// Mountains at dusk, as wide as a camera's photo.
Future<Uint8List> landscape() => picture(800, 600, (canvas) {
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 800, 600),
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(0, 600),
        const [Color(0xFF2B3A67), Color(0xFFB4637A), Color(0xFFF2A65A)],
        const [0, .55, .8],
      ),
  );
  canvas.drawCircle(const Offset(470, 330), 38, Paint()..color = const Color(0xFFFFE9C4));
  for (final (y, colour) in [(420.0, const Color(0xFF5B3A5E)), (490.0, const Color(0xFF2A1D3A))]) {
    final path = Path()..moveTo(0, 600);
    for (var x = 0; x <= 800; x += 100) {
      path.lineTo(x + 0, y + ((x ~/ 100).isEven ? 0 : -70));
    }
    canvas.drawPath(path..lineTo(800, 600), Paint()..color = colour);
  }
});

/// The app around the pages under test, and what they asked the phone for.
class BackgroundApp {
  BackgroundApp(this.dir);

  static final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  static const telecom = MethodChannel('com.syedarhamraza.dialer/telecom');

  final Directory dir;

  /// Every call to the phone since the start.
  final calls = <MethodCall>[];

  /// What the photo picker answers: bytes, null for cancelled, or an error.
  Object? picked;

  /// What cutting a photo answers: any photo, or null to fail.
  Uint8List? cropped;

  /// Contact ids and their photos.
  final contactPhotos = <String, Uint8List>{};
  final boundary = GlobalKey();

  static Future<BackgroundApp> start(WidgetTester tester) async {
    final dir = Directory.systemTemp.createTempSync('call_bg_app');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows: a decoded photo keeps its file open. It's in the system's temp folder.
      }
    });
    final app = BackgroundApp(dir);
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    DialerPrefs.instance.answerStyle.value = 'two';
    DialerPrefs.instance.callEffects.value = 'full';
    // Photos read in another test finished in its clock, not this one's.
    ContactsRepository.instance.forgetPhotos();
    CallBackgrounds.instance
      ..useFolder('${dir.path}/call_bg')
      ..newCall();
    messenger
      ..setMockMethodCallHandler(telecom, (call) async {
        app.calls.add(call);
        switch (call.method) {
          case 'pickPhoto':
            final picked = app.picked;
            if (picked is Exception) throw picked;
            return picked;
          case 'cropPhoto':
            return app.cropped ?? (throw PlatformException(code: 'FAILED'));
          default:
            return null;
        }
      })
      ..setMockMethodCallHandler(const MethodChannel('flutter_contacts'), (call) async {
        app.calls.add(call);
        if (call.method != 'crud.get') return null;
        final id = (call.arguments as Map)['id'] as String;
        final photo = switch (app.contactPhotos[id]) {
          final bytes? => base64Encode(bytes), // as the plugin sends it
          null => null,
        };
        return {
          'id': id,
          'displayName': 'Test',
          'photo': {'fullSize': photo, 'thumbnail': photo},
        };
      });
    app.size(tester, const Size(420, 933));
    return app;
  }

  /// A window of [size]; [screen] is the whole phone, for a split one.
  void size(WidgetTester tester, Size size, {Size? screen, double bar = 28}) {
    tester.view.physicalSize = size * 1.5;
    tester.view.devicePixelRatio = 1.5;
    tester.view.display.size = (screen ?? size) * 1.5;
    tester.view.display.devicePixelRatio = 1.5;
    tester.view.padding = FakeViewPadding(top: bar * 1.5, bottom: 16 * 1.5);
    tester.view.viewPadding = FakeViewPadding(top: bar * 1.5, bottom: 16 * 1.5);
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
  }

  Future<void> show(
    WidgetTester tester,
    Widget page, {
    Locale? locale,
    double text = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: OneUITheme.lightTheme,
          darkTheme: OneUITheme.darkTheme,
          scrollBehavior: OneUITheme.scrollBehavior,
          builder: (context, child) => DesignWidth(
            child: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
                child: Directionality(textDirection: direction, child: child!),
              ),
            ),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
                  child: const Text('Open the page'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Open the page'));
    await settle(tester);
  }

  /// Lets files and photos load in real time, then everything come to rest.
  static Future<void> settle(WidgetTester tester, {int rounds = 4}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// Gives files real time, turn by turn, until [done].
  static Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue, reason: 'still waiting');
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<ui.Image> shot({double ratio = 1.5}) =>
      (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: ratio);

  /// Writes what's on screen to `build/call-previews/<name>.png`, when asked to.
  Future<void> capture(WidgetTester tester, String name) async {
    if (!drawPreviews) return;
    await tester.runAsync(() async {
      final image = await shot();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = File('build/call-previews/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    });
  }
}
