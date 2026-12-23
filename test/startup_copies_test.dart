import 'dart:convert';
import 'dart:io';

import 'package:dialer/core/contacts/contacts_repository.dart';
import 'package:dialer/features/blocking/blocking_repository.dart';
import 'package:dialer/features/recents/call_log.dart';
import 'package:dialer/features/recents/call_log_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'temp_folder.dart';

/// The copies a cold start reads before its first frame.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final repo = ContactsRepository.instance;
  late Directory dir;

  /// Call [id] of a log, newest first, 30 calls a day.
  Map<Object?, Object?> call(int id, String number) => {
    'id': id,
    'number': number,
    'type': 'incoming',
    'date': DateTime(2026, 1, 31 - id ~/ 30, 12).millisecondsSinceEpoch - id,
    'presentation': 'allowed',
  };

  List<Object?> row(String id, String name, List<String> numbers, {int? photoId}) => [
    id, name, null, null, null, false,
    [for (final n in numbers) [n, 'mobile', null, false, n]],
    ['com.google|me'], photoId, 1, //
  ];

  void answer(String channel, Object? Function(MethodCall) reply) =>
      messenger.setMockMethodCallHandler(MethodChannel(channel), (call) async => reply(call));

  void access(String status) => answer('flutter_contacts', (_) => status);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('startup_copies');
    ContactsRepository.cacheFile = () async => File('${dir.path}/contacts.json');
    CallLogRepository.cacheFile = () async => File('${dir.path}/call_log.json');
    numberHome = (code: '92', trunk: '0');
  });

  tearDown(() async {
    numberHome = null;
    repo.debugSetContacts(const []);
    BlockingRepository.instance.numbers.value = const [];
    await deleteTempFolder(dir);
  });

  Future<void> read(List<List<Object?>> contacts) async {
    answer('com.syedarhamraza.dialer/data', (_) => utf8.encode(jsonEncode(contacts)));
    final before = repo.revision.value;
    repo.reload();
    while (repo.revision.value == before) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('the call log keeps only its newest calls for the first frame, and still shows them all', () async {
    answer('com.syedarhamraza.dialer/call_log', (_) => [for (var i = 0; i < 500; i++) call(i, '0300 1234567')]);
    await CallLogRepository.instance.start();
    expect(CallLogRepository.instance.calls.value.length, 500);
    final file = File('${dir.path}/call_log.json');
    while (!file.existsSync() || file.lengthSync() == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final saved = jsonDecode(await file.readAsString()) as List;
    expect(saved.length, 210); // 200, then to the end of that day, so no row's count grows later
    expect((saved.first as Map)['id'], 0);
  });

  test('the newest callers have their name, photo and block before the contacts are read', () async {
    access('granted');
    CallLogRepository.instance.calls.value = [CallLogEntry.fromMap(call(1, '+92 300 1234567'))];
    await read([
      row('1', 'Ann', ['0300 1234567'], photoId: 5),
      row('2', 'Bea', ['0300 7654321']),
    ]);
    repo.debugSetPhoto('1', Uint8List.fromList([1, 2, 3]));
    BlockingRepository.instance.numbers.value = const ['0300 1112223'];
    await repo.saveCallers();

    // A new process.
    BlockingRepository.instance.numbers.value = const [];
    repo.debugSetContacts(const []);
    expect(repo.contactFor('0300 1234567'), isNull);
    await repo.preloadCallers();
    final ann = repo.contactFor('0300 1234567')!;
    expect((ann.name, ann.photoKey), ('Ann', '5@1'));
    expect(ann.accounts, ['com.google|me']);
    expect(repo.cachedThumbnail('1'), [1, 2, 3]);
    expect(BlockingRepository.instance.isBlocked('0300 1112223'), isTrue);
    // Only some of the contacts: nobody else counts as deleted yet.
    expect(repo.loaded, isFalse);
    expect(repo.contactFor('0300 7654321'), isNull);
  });

  test('without contacts access the saved callers stay unread', () async {
    File('${dir.path}/callers.json').writeAsStringSync(
      jsonEncode({
        'contacts': [
          ['1', 'Ann', ['0300 1234567'], ['0300 1234567'], ['mobile'], false, -1, 'ann', <String>[], null, ''], //
        ],
        'photos': <String, String>{},
        'blocked': <String>[],
      }),
    );
    access('denied');
    await repo.preloadCallers();
    expect(repo.contactFor('0300 1234567'), isNull);
    access('granted');
    await repo.preloadCallers();
    expect(repo.contactFor('0300 1234567')?.name, 'Ann');
  });

  test('a long list, read on another isolate, matches numbers with the SIM country like a short one', () async {
    // The same number twice, written two ways: one number once the country is known.
    final twice = ['0300 1234567', '+92 300 1234567'];
    await read([
      row('1', 'Ann', twice),
      for (var i = 0; i < 3000; i++) row('x$i', 'Caller $i', ['0301 ${1000000 + i}']),
    ]);
    expect(repo.contactFor('0300 1234567')!.numbers, ['0300 1234567']);
    expect(numberHome, (code: '92', trunk: '0'));
  });
}
