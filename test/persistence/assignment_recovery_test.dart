import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cruiseplanner/commands/local_commands.dart';
import 'package:cruiseplanner/services/documents/document_import_service.dart';
import 'package:cruiseplanner/services/share/share_intake_service.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

const url = 'https://example.invalid/page';
const owner = Target('root', Entity.excursion, 'walk');
final pdf = Uint8List.fromList([1, 2, 3]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final request in [Assignment.file, Assignment.link, Assignment.snapshot]) {
    test('single ${request.name} assignment rejects retargeting and preserves a later unlink', () async {
      final fixture = await Fixture.create();
      addTearDown(fixture.dispose);
      final store = fixture.open();
      await store.migrate(source);
      final commands = LocalCommands(store, origin: 'device');
      final input = request == Assignment.link
          ? DocumentImportService.prepareLink(url)
          : DocumentImportService.prepareBytes(pdf, fileName: 'file.pdf',
              sourceUrl: request == Assignment.snapshot ? url : null);
      final result = await commands.assign(owner, 'item', request, [input]);
      expect(result.documentState['receipts'], hasLength(1));
      final removed = await commands.detach(owner, result.records.last.id, result);
      final replayed = await commands.assign(owner, 'item', request, [input]);
      expect(replayed.revision, removed.revision);
      expect(replayed.records.last.deleted, isTrue);
      await expectLater(commands.assign(const Target.root('root'), 'item',
          request, [input]), throwsStateError);
    });
  }

  test('combined assignment retries every interruption exactly once', () async {
    int? count;
    for (var cut = 0; cut <= (count ?? 0); cut++) {
      final fixture = await Fixture.create();
      try {
        await fixture.open().migrate(source);
        final files = InterruptedFiles(cut);
        final commands = LocalCommands(fixture.open(files), origin: 'device');
        final inputs = [
          DocumentImportService.prepareLink(url),
          DocumentImportService.prepareBytes(pdf, fileName: 'snapshot.pdf',
              sourceUrl: url),
        ];
        final write = commands.assign(owner, 'item', Assignment.combined, inputs);
        if (cut == 0) {
          await write;
          count = files.events.length;
          expect(count, greaterThan(5));
        } else {
          await expectLater(write, throwsA(isA<FileSystemException>()));
        }
        final reopened = fixture.open();
        final recovered = await reopened.read();
        expect(recovered.documentState['receipts'],
            hasLength(recovered.revision == 1 ? 0 : 2));
        final retry = LocalCommands(reopened, origin: 'device');
        final result = await retry.assign(owner, 'item', Assignment.combined, inputs);
        expect(result.revision, 2, reason: 'cut $cut');
        expect(result.cruiseState['links'], hasLength(2));
        final receipts = result.documentState['receipts'] as List;
        expect(receipts.where((r) => r['urlCommitted']), hasLength(1));
        expect(receipts.where((r) => r['pdfCommitted']), hasLength(1));
        final links = result.cruises.single.excursions.single.documentIds;
        for (final receipt in receipts) {
          expect(links, contains(receipt['document']));
        }
        expect(await fixture.original(receipts.last['document']).readAsBytes(), pdf);
        await expectLater(retry.assign(owner, 'item', Assignment.link, [inputs.first]),
            throwsStateError);
      } finally {
        await fixture.dispose();
      }
    }
  });

  test('legacy queue keeps failed assignment and acknowledges after recovery without capture', () async {
    final fixture = await Fixture.create();
    addTearDown(fixture.dispose);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const key = 'share_intake_queue_v1';
    SharedPreferences.setMockInitialValues({
      key: jsonEncode([{
        'id': 'batch', 'source': 'initialLaunch', 'receivedAt': timestamp,
        'items': [
          {'kind': 'url', 'value': url},
          {'kind': 'url', 'value': url},
          {'kind': 'url', 'value': 'https://example.invalid/other'},
        ],
      }]),
    });
    final queue = ShareIntakeService();
    await queue.initialize();
    final store = fixture.open();
    await store.migrate(source);
    final commands = LocalCommands(store, origin: 'device');
    await expectLater(queue.assignPending(commands,
        queue.pendingBatches.single.items.first, owner, Assignment.combined),
        throwsStateError);
    expect(queue.pendingItemCount, 3);
    final prefs = await SharedPreferences.getInstance();
    final items = jsonDecode(prefs.getString(key)!).single['items'];
    final item = items.first['itemId'];
    expect(item, isNotNull);
    final committed = await commands.assign(owner, jsonEncode(['batch', item]),
        Assignment.combined, [
          DocumentImportService.prepareLink(url),
          DocumentImportService.prepareBytes(pdf, fileName: 'capture.pdf',
              sourceUrl: url),
        ]);
    await queue.assignPending(LocalCommands(fixture.open(), origin: 'device'),
        queue.pendingBatches.single.items[1], owner, Assignment.combined);
    expect((await store.read()).revision, committed.revision);
    expect(queue.pendingBatches.single.items.single.itemId, items.last['itemId']);
    expect(jsonDecode(prefs.getString(key)!).single['items'], hasLength(1));
    await queue.assignPending(commands, queue.pendingBatches.single.items.single,
        owner, Assignment.link);
    expect(queue.pendingItemCount, 0);
    expect((await store.read()).documentState['receipts'], hasLength(3));
  });
}
