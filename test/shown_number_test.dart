import 'package:dialer/app/main_shell.dart';
import 'package:dialer/core/contacts/contacts_repository.dart';
import 'package:dialer/core/contacts/shown_number.dart';
import 'package:dialer/core/prefs/dialer_prefs.dart';
import 'package:dialer/core/telecom/call_info.dart';
import 'package:dialer/features/blocking/blocking_repository.dart';
import 'package:dialer/features/blocking/blocking_screen.dart';
import 'package:dialer/features/contacts/contact_picker_screen.dart';
import 'package:dialer/features/in_call/call_screen_widgets.dart' as in_call;
import 'package:dialer/features/keypad/keypad_screen.dart';
import 'package:dialer/features/recents/call_details_screen.dart';
import 'package:dialer/features/recents/call_log.dart';
import 'package:dialer/features/recents/call_log_repository.dart';
import 'package:dialer/features/recents/recents_screen.dart';
import 'package:dialer/features/search/search.dart';
import 'package:dialer/l10n/l10n.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// A number looks the same on every screen, and a name the network sent shows on all of its calls.
/// The rows are what `CallLogSource.kt` and `ContactsSource.kt` send.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final contacts = ContactsRepository.instance;
  final log = CallLogRepository.instance;
  final en = lookupAppLocalizations(const Locale('en'));
  final native = <MethodCall>[];
  var id = 0;

  CallLogEntry call(String number, {String? formatted, String? cached, String? network, String? app}) {
    rememberSpacing(number, formatted); // as CallLogRepository does with each row it reads
    return CallLogEntry.fromMap({
      'id': ++id,
      'number': number,
      'formatted': formatted,
      'name': cached,
      'networkName': network,
      'type': 'incoming',
      'date': DateTime(2026, 12, 1, 12).millisecondsSinceEpoch - id * 86400000,
      'presentation': 'allowed',
      'appPackage': app,
      'app': app,
    });
  }

  /// A contact's row: each phone is (number, spaced).
  List<Object?> person(String id, String? name, List<(String, String?)> phones) => [
    id,
    name,
    name,
    null,
    null,
    false,
    [
      for (final (number, spaced) in phones) [number, 'mobile', null, false, spaced],
    ],
    <String>['com.google|ann@x.com'],
    null,
    1,
  ];

  void save(List<List<Object?>> rows) =>
      contacts.debugReload(ContactsRepository.entriesFrom(rows, order: 'first', sortBy: 'first'));

  final ali = person('1', 'Ali', [('03001234567', '0300 1234567')]);

  setUp(() {
    numberHome = (code: '92', trunk: '0');
    native.clear();
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in ['flutter_contacts', 'com.syedarhamraza.dialer/call_state']) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), (_) async => null);
    }
    messenger.setMockMethodCallHandler(const MethodChannel('com.syedarhamraza.dialer/telecom'), (c) async {
      native.add(c);
      return c.method == 'getBlocking' ? <String, Object>{} : null;
    });
    // Someone else is saved, so the contacts count as read.
    save([
      person('9', 'Zara', [('03339876543', '0333 9876543')]),
    ]);
  });
  tearDown(() {
    numberHome = null;
    log.calls.value = [];
    contacts.debugSetContacts([]);
    BlockingRepository.instance.numbers.value = [];
    DialerPrefs.instance.language.value = 'system';
  });

  Future<void> open(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: OneUITheme.darkTheme,
        home: Scaffold(body: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('who a call was with', () {
    test('a name from the network shows on every call of the number, spaced number without one', () {
      expect(callerName(en, call('03001234567', formatted: '0300 1234567', network: 'Ali Traders')), 'Ali Traders');
      expect(callerName(en, call('03217654321', formatted: '0321 7654321')), '0321 7654321');
      expect(callerName(en, call('+442079460000', formatted: '+44 20 7946 0000')), '+44 20 7946 0000');
      expect(callerName(en, call('*123#')), '*123#');
    });

    test('a saved contact always wins, and an old contact name never beats the network', () {
      final c = call('03001234567', formatted: '0300 1234567', cached: 'Deleted Contact', network: 'Ali Traders');
      expect(callerName(en, c), 'Ali Traders');
      save([ali]);
      expect(callerName(en, c), 'Ali');
    });

    test("until the contacts are read, and for an app's calls, the name Android kept comes first", () {
      expect(
        callerName(en, call('03001234567', cached: 'Ali (WhatsApp)', network: 'Ali Traders', app: 'com.whatsapp')),
        'Ali (WhatsApp)',
      );
      contacts.debugSetContacts([]);
      expect(callerName(en, call('03001234567', cached: 'Ali', network: 'Ali Traders')), 'Ali');
    });

    test('the keypad finds unsaved numbers under the same name', () {
      final calls = [
        call('03001234567', formatted: '0300 1234567', cached: 'Deleted Contact', network: 'Ali Traders'),
        call('+923217654321', formatted: '+92 321 7654321'),
      ];
      expect(recentNumbers(calls).map((r) => r.name), ['Ali Traders', '+92 321 7654321']);
    });
  });

  group("a contact's number", () {
    test('is shown in the form it was saved in, whatever form called', () {
      save([ali]);
      // The live call: Telecom hands over "+92…", the contact says "0300…" but has no name on file here.
      save([
        person('1', null, [('03001234567', '0300 1234567')]),
      ]);
      final live = CallInfo(
        id: '1',
        number: '+923001234567',
        state: CallState.active,
        formattedNumber: '+92 300 1234567',
      );
      expect(in_call.callerName(en, live), '0300 1234567');
    });

    test("is the typed copy, not a chat app's +92 one", () {
      final [c] = ContactsRepository.entriesFrom(
        [
          person('1', 'Ali', [
            ('+923001234567', '+92 300 1234567'), // WhatsApp's, read first
            ('0300-1234567', '0300 1234567'),
          ]),
        ],
        order: 'first',
        sortBy: 'first',
      );
      expect(c.numbers, ['0300-1234567']);
    });

    test('names a contact saved without a name', () {
      final [c] = ContactsRepository.entriesFrom(
        [
          [
            '1',
            '03001234567',
            null,
            null,
            null,
            false,
            [
              ['03001234567', 'mobile', null, false, '0300 1234567'],
            ],
            <String>[],
            null,
            1,
          ],
        ],
        order: 'first',
        sortBy: 'first',
      );
      expect(c.name, '0300 1234567');
    });

    test('is found by its digits and highlighted where it is spaced', () {
      save([ali]);
      for (final query in ['0123456', '00 1234']) {
        final hit = searchContacts(contacts.contacts.value, query).single;
        expect(hit.number, '0300 1234567');
        final (from, to) = hit.numberRange!;
        expect(hit.number.substring(from, to).replaceAll(' ', ''), query.replaceAll(' ', ''));
      }
    });

    test('a new spacing counts as a change, so the lists redraw', () {
      final [raw] = ContactsRepository.entriesFrom(
        [
          person('1', 'Ali', [('03001234567', null)]),
        ],
        order: 'first',
        sortBy: 'first',
      );
      final [spaced] = ContactsRepository.entriesFrom([ali], order: 'first', sortBy: 'first');
      expect(ContactsRepository.sameContacts([raw], [spaced]), isFalse);
      Map<String, Object?> row(String? formatted, String? network) => {
        'id': 1,
        'number': '03001234567',
        'date': 0,
        'type': 'missed',
        'formatted': formatted,
        'networkName': network,
      };
      final before = CallLogEntry.fromMap(row(null, null));
      expect(CallLogRepository.sameCalls([before], [CallLogEntry.fromMap(row('0300 1234567', null))]), isFalse);
      expect(CallLogRepository.sameCalls([before], [CallLogEntry.fromMap(row(null, 'Ali Traders'))]), isFalse);
    });
  });

  testWidgets('Recents shows a caller the same on every row, and the saved form under a name', (tester) async {
    save([ali]);
    log.calls.value = [
      call('+923001234567', formatted: '+92 300 1234567'), // Ali, saved as 0300…
      call('+923217654321', formatted: '+92 321 7654321', network: 'Sara Textiles'),
      call('+923217654321', formatted: '+92 321 7654321', network: 'Sara Textiles'),
      call('03451112223', formatted: '0345 1112223'),
    ];
    await open(tester, const RecentsScreen());
    expect(find.text('Ali'), findsOneWidget);
    expect(find.text('0300 1234567'), findsOneWidget);
    expect(find.text('Sara Textiles'), findsNWidgets(2));
    expect(find.text('+92 321 7654321'), findsNWidgets(2));
    // Named by its number: shown once, with the call's kind under it.
    expect(find.text('0345 1112223'), findsOneWidget);
    expect(find.textContaining('+923'), findsNothing);
  });

  testWidgets('scrolling 500 calls asks Android to space nothing', (tester) async {
    log.calls.value = [for (var i = 0; i < 500; i++) call('0300${1000000 + i}', formatted: '0300 ${1000000 + i}')];
    await open(tester, const RecentsScreen());
    expect(find.text('0300 1000000'), findsOneWidget);
    for (var i = 0; i < 10; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.text('0300 1000000'), findsNothing);
    expect(native.where((c) => c.method == 'describeNumbers' || c.method == 'formatAsYouType'), isEmpty);
  });

  testWidgets("an unsaved number's page shows it once, spaced", (tester) async {
    final c = call('+923217654321', formatted: '+92 321 7654321');
    log.calls.value = [c];
    await open(tester, CallDetailsScreen(call: c));
    expect(find.text('+92 321 7654321'), findsOneWidget);
    expect(find.text('+923217654321'), findsNothing);
  });

  testWidgets('the keypad lists saved and unsaved numbers spaced, with the typed digits lit', (tester) async {
    save([ali]);
    final matches = keypadMatches('1234', contacts.contacts.value, [
      call('+923211234000', formatted: '+92 321 1234000'),
    ]);
    expect(matches.map((m) => m.number), ['03001234567', '+923211234000'], reason: 'calls still dial the real number');
    log.calls.value = [call('+923211234000', formatted: '+92 321 1234000')];
    final input = ValueNotifier('1234');
    await open(tester, KeypadScreen(input: input, isActive: true, open: ValueNotifier(true)));
    expect(find.text('0300 1234567', findRichText: true), findsOneWidget);
    expect(find.text('+92 321 1234000', findRichText: true), findsOneWidget);
  });

  testWidgets('picking from recent calls shows the same name and number, and picks the real one', (tester) async {
    save([ali]);
    log.calls.value = [
      call('+923001234567', formatted: '+92 300 1234567'),
      call('03217654321', formatted: '0321 7654321', network: 'Sara Textiles'),
    ];
    List<String>? picked;
    await open(
      tester,
      Builder(
        builder: (context) =>
            TextButton(onPressed: () async => picked = await pickNumbers(context), child: const Text('Pick')),
      ),
    );
    await tester.tap(find.text('Pick'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calls'));
    await tester.pumpAndSettle();
    expect(find.text('0300 1234567'), findsWidgets);
    expect(find.text('Sara Textiles'), findsOneWidget);
    expect(find.text('0321 7654321'), findsOneWidget);
    await tester.tap(find.text('Sara Textiles'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(picked, ['03217654321']);
  });

  testWidgets('blocking one number asks about it spaced', (tester) async {
    log.calls.value = [call('+923217654321', formatted: '+92 321 7654321')];
    await open(tester, const MainShell());
    tester.widget<KeypadScreen>(find.byType(KeypadScreen)).open.value = false;
    await tester.pumpAndSettle();
    await tester.longPress(find.text('+92 321 7654321'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block'));
    await tester.pumpAndSettle();
    expect(find.text('Block +92 321 7654321?'), findsOneWidget);
    navDock.value = null;
  });

  testWidgets('the block list is spaced in one request', (tester) async {
    final asked = <List<Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.syedarhamraza.dialer/telecom'),
      (c) async {
        if (c.method == 'getBlocking') {
          return <String, Object>{
            'allowed': ['03451112223', '+442079460000'],
          };
        }
        if (c.method != 'describeNumbers') return null;
        asked.add((c.arguments as Map)['numbers'] as List);
        return [
          {'formatted': '0345 1112223', 'location': null},
          {'formatted': '+44 20 7946 0000', 'location': null},
        ];
      },
    );
    await BlockingRepository.instance.load();
    await open(tester, const NumberListScreen(allow: true));
    expect(find.text('0345 1112223'), findsOneWidget);
    expect(find.text('+44 20 7946 0000'), findsOneWidget);
    expect(asked, hasLength(1));
    BlockingRepository.instance.allowed.value = [];
  });

  test('in Arabic a number holds together inside a sentence', () {
    final c = call('+923001234567', formatted: '+92 300 1234567');
    expect(callerText(c), '+92 300 1234567');
    DialerPrefs.instance.language.value = 'ar';
    expect(callerText(c), '\u2066+92 300 1234567\u2069');
    // Names keep their own direction.
    expect(callerText(call('03001234567', network: 'Ali Traders')), 'Ali Traders');
  });
}
