import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cruiseplanner/commands/local_commands.dart';
import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/documents/document_record.dart';
import 'package:cruiseplanner/models/route/sea_day_item.dart';
import 'package:cruiseplanner/persistence/local_files.dart';
import 'package:cruiseplanner/persistence/local_persistence.dart';
import 'package:cruiseplanner/services/documents/document_import_service.dart';
import 'package:cruiseplanner/services/share/share_intake_service.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../persistence/fixtures.dart';

const root = Target.root('root');
const other = Target.root('other');
const sea = Target('root', Entity.seaDay, 'active');
const owners = [root, sea, Target('root', Entity.portCall, 'port'),
  Target('root', Entity.excursion, 'walk'), Target('root', Entity.train, 'train')];
final now = DateTime.utc(2026);
const bytes = [5, 6, 7];
const sourceUrl = 'https://example.invalid/page';
PreparedDocument snapshot({String url = sourceUrl, String? effectiveUrl}) =>
    DocumentImportService.prepareBytes(Uint8List.fromList(bytes),
        fileName: 'snapshot.pdf', sourceUrl: url, effectiveUrl: effectiveUrl);

PreparedDocument input() => DocumentImportService.prepareBytes(
    Uint8List.fromList(bytes), fileName: 'example.pdf');

class _DelayedStage extends LocalFiles {
  final written = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<void> writeNew(String path, Stream<List<int>> data) async {
    await super.writeNew(path, data);
    if (path.endsWith('.part')) {
      written.complete();
      await resume.future;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Fixture fixture;
  late LocalCommands commands;
  late LocalSnapshot initial;
  setUp(() async {
    fixture = await Fixture.create();
    addTearDown(fixture.dispose);
    final store = fixture.open();
    final migrated = await store.migrate(source);
    final c = migrated.cruises.single;
    commands = LocalCommands(store, origin: 'device', clock: () => now,
        confirmLocalDeletion: true);
    await commands.create(other, Cruise(id: 'other', title: 'Other',
        ship: c.ship, period: c.period));
    initial = await commands.create(sea, SeaDayItem(id: 'active', date: now));
  });

  for (final owner in owners) {
    for (final deleting in [false, true]) {
      test('${owner.entity.name} final reference, delete owner = $deleting', () async {
        final saved = await commands.importAndAttach(owner, input());
        final id = saved.records.last.id;
        Future<LocalSnapshot> remove() => deleting
            ? commands.delete(owner) : commands.detach(owner, id, saved);
        final removed = await remove();
        expect(removed.records.last.deleted, isTrue);
        expect((await remove()).commitId, removed.commitId);
        final refs = (removed.documentState['owners'] as List)
            .where((r) => r['document'] == id);
        expect(refs.length, deleting ? 1 : 0);
        if (deleting) expect(refs.single['historical'], isTrue);
        expect(removed.documentState['decisions'].last['action'], 'delete');
        expect(removed.documentState['pending'].any((r) =>
            r['operation'] == 'retentionReview' && r['resource'] == id), isTrue);
        expect(await fixture.original(id).readAsBytes(), bytes);
      });
    }
  }

  test('owner deleted during staging blocks publication', () async {
    final files = _DelayedStage();
    final importer = LocalCommands(fixture.open(files), origin: 'device');
    final pending = importer.importAndAttach(sea, input());
    await files.written.future;
    final removed = await commands.delete(sea);
    files.resume.complete();
    await expectLater(pending, throwsStateError);
    final latest = await fixture.open().read();
    expect(latest.commitId, removed.commitId);
    expect(latest.documentState['records'], initial.documentState['records']);
    expect(latest.cruiseState['links'], isEmpty);
  });

  test('delayed import cannot recreate a newer unlink after deduplication', () async {
    final files = _DelayedStage();
    final importer = LocalCommands(fixture.open(files), origin: 'device');
    final pending = importer.importAndAttach(sea, input());
    await files.written.future;
    final saved = await commands.importAndAttach(other, input());
    final id = saved.records.last.id;
    final linked = await commands.attach(sea, id, saved);
    final removed = await commands.detach(sea, id, linked);
    files.resume.complete();
    await expectLater(pending, throwsStateError);

    final latest = await fixture.open().read();
    expect(latest.commitId, removed.commitId);
    expect(latest.cruiseState['links'].last['action'], 'unlink');
    expect(latest.records.last.deleted, isFalse);
    expect(latest.cruises.last.documentIds, [id]);
    expect(latest.cruises.first.route.last.toMap()['documentIds'], isEmpty);
    final explicit = await commands.importAndAttach(sea, input());
    expect(explicit.cruises.first.route.last.toMap()['documentIds'], [id]);
    expect(explicit.documentState['records'], saved.documentState['records']);
  });

  test('stale PDF link aborts both assignment parts and leaves queue pending', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const key = 'share_intake_queue_v1';
    SharedPreferences.setMockInitialValues({
      key: jsonEncode([{
        'id': 'batch', 'source': 'initialLaunch', 'receivedAt': timestamp,
        'items': [{'kind': 'url', 'value': sourceUrl}],
      }]),
    });
    final queue = ShareIntakeService();
    await queue.initialize();
    // Only the PDF needs staging. The URL would be linked first at commit.
    await commands.importAndAttach(other, DocumentImportService.prepareLink(sourceUrl));
    final files = _DelayedStage();
    final importer = LocalCommands(fixture.open(files), origin: 'device');
    final pending = queue.assignPending(importer, queue.pendingBatches.single.items.single,
        sea, Assignment.combined, snapshot: Uint8List.fromList(bytes));
    await files.written.future;
    final saved = await commands.importAndAttach(other, snapshot());
    final id = saved.records.last.id;
    final linked = await commands.attach(sea, id, saved);
    final removed = await commands.detach(sea, id, linked);
    files.resume.complete();
    await expectLater(pending, throwsStateError);

    final latest = await fixture.open().read();
    expect(latest.commitId, removed.commitId);
    expect(latest.cruises.first.route.last.toMap()['documentIds'], isEmpty);
    expect(latest.documentState['receipts'], isEmpty);
    expect(queue.pendingItemCount, 1);
    final prefs = await SharedPreferences.getInstance();
    final stored = jsonDecode(prefs.getString(key)!).single['items'].single;
    expect(stored['itemId'], isNotNull);
    expect(stored['itemId'], queue.pendingBatches.single.items.single.itemId);
  });

  for (final (label, alternative) in [
    ('local file', input()),
    ('different source', snapshot(url: 'https://example.invalid/other')),
    ('different effective host', snapshot(effectiveUrl: 'https://cdn.invalid/page')),
  ]) {
    for (final reverse in [false, true]) {
      test('incompatible PDF provenance: $label, reverse = $reverse', () async {
        final original = snapshot();
        final first = reverse ? alternative : original;
        final second = reverse ? original : alternative;
        final saved = await commands.importAndAttach(root, first);
        await expectLater(commands.importAndAttach(other, second), throwsStateError);
        final latest = await fixture.open().read();
        expect(latest.commitId, saved.commitId);
        expect(latest.records.last.toJson(), first.record.toJson());
        expect(latest.cruises.last.documentIds, isEmpty);
        expect(await fixture.original(first.record.id).readAsBytes(), bytes);
      });
    }
  }

  for (final mismatch in ['origin', 'snapshot status']) {
    test('reject a stored $mismatch mismatch even with the same URL', () async {
      final saved = await commands.importAndAttach(root, snapshot());
      final changed = await fixture.open().commit(
        expectedRevision: saved.revision,
        change: (draft) {
          final record = draft.records.last;
          draft.records.last = mismatch == 'origin'
              ? record.copyWith(origin: DocumentOrigin.localFile)
              : record.copyWith(snapshotStatus: DocumentSnapshotStatus.failed);
        },
      );
      await expectLater(commands.importAndAttach(other, snapshot()), throwsStateError);
      expect((await fixture.open().read()).commitId, changed.commitId);
    });
  }

  test('matching URL provenance reuses the first capture and its metadata', () async {
    final first = await commands.importAndAttach(root, snapshot());
    final shared = await commands.importAndAttach(other, snapshot());
    expect(shared.documentState['records'], first.documentState['records']);
    expect(shared.cruises.last.documentIds, [first.records.last.id]);
  });

  test('concurrent imports, descendant deletion and last use across cruises', () async {
    await Future.wait([for (final owner in [...owners, other])
      commands.importAndAttach(owner, input())]);
    final saved = await fixture.open().read();
    expect(saved.records.length, initial.records.length + 1);
    final id = saved.records.last.id;
    expect(saved.cruiseState['links'], hasLength(6));
    expect((await commands.importAndAttach(other, input())).revision, saved.revision);
    final deleted = await commands.delete(root);
    expect(deleted.records.last.deleted, isFalse);
    expect((deleted.documentState['owners'] as List)
        .where((r) => r['document'] == id && r['historical']), hasLength(5));
    expect(deleted.documentState['pending'].any((r) =>
        r['resource'] == 'unknown' && r['operation'] == 'reviewReferences'), isTrue);
    expect((await commands.detach(other, id, saved)).records.last.deleted, isTrue);
    await expectLater(commands.importAndAttach(other, input()), throwsStateError);
  });

  test('retention boundary, stale relink, verified restore and permanent deletion', () async {
    final saved = await commands.importAndAttach(sea, input());
    final id = saved.records.last.id;
    final removed = await commands.detach(sea, id, saved);
    final decision = removed.documentState['decisions'].last;
    final until = now.add(const Duration(days: 365));
    expect(retention(removed, id), Retention.protected);
    expect(retention(removed, 'b', trustedUtc: until), Retention.protected);
    expect(retention(removed, id, trustedUtc: until.subtract(
        const Duration(microseconds: 1))), Retention.protected);
    expect(retention(removed, id, trustedUtc: until), Retention.reviewDue);
    await expectLater(commands.attach(root, id, saved), throwsStateError);
    await expectLater(commands.restore(root, id, deletion: 'stale'), throwsStateError);
    await fixture.original(id).delete();
    await expectLater(commands.restore(root, id, deletion: decision['id']),
        throwsFormatException);
    expect((await fixture.open().read()).revision, removed.revision);
    await fixture.put(id, bytes);
    final restored = await commands.restore(root, id, deletion: decision['id']);
    expect(restored.records.last.deleted, isFalse);
    expect(restored.documentState['decisions'].last['predecessors'], [decision['id']]);
    expect(restored.documentState['decisions'], contains(equals(decision)));
    expect(retention(restored, id, trustedUtc: until), Retention.protected);
    final offline = LocalCommands(fixture.open(), origin: 'offline');
    final again = await offline.detach(root, id, restored);
    expect(again.documentState['decisions'].last['confirmedUtc'], isNull);
    expect(retention(again, id, trustedUtc: until), Retention.protected);
    await expectLater(commands.restore(root, id, deletion: decision['id']), throwsStateError);
    expect(await fixture.original(id).readAsBytes(), bytes);
  });

  test('late detach cannot remove a newer link to the same owner', () async {
    final saved = await commands.importAndAttach(sea, input());
    final id = saved.records.last.id;
    final shared = await commands.attach(other, id, saved);
    final removed = await commands.detach(sea, id, shared);
    expect(removed.records.last.deleted, isFalse);
    await expectLater(commands.attach(sea, id, saved), throwsStateError);
    final relinked = await commands.attach(sea, id, removed);
    await expectLater(commands.detach(sea, id, shared), throwsStateError);
    expect((await fixture.open().read()).revision, relinked.revision);
  });

  test('incomparable offline decisions protect historical use', () async {
    final saved = await commands.importAndAttach(sea, input());
    final id = saved.records.last.id;
    await fixture.open().commit(expectedRevision: saved.revision, change: (draft) {
      draft.decisions.add({
        'id': 'offline', 'document': id, 'origin': 'other',
        'action': 'delete', 'predecessors': [], 'confirmedUtc': null,
        'retainUntilUtc': null,
      });
    });
    final result = await commands.delete(sea);
    expect(result.records.last.deleted, isFalse);
    expect(result.documentState['pending'].last['operation'], 'reviewReferences');
    await expectLater(commands.attach(other, id, saved), throwsStateError);
  });

  for (final damage in [null, [5, 6], [7, 6, 5]]) {
    test('reject reuse with missing or altered bytes $damage', () async {
      final saved = await commands.importAndAttach(root, input());
      final file = fixture.original(saved.records.last.id);
      if (damage == null) {
        await file.delete();
      } else {
        await file.writeAsBytes(damage);
      }
      await expectLater(commands.importAndAttach(other, input()), throwsFormatException);
      expect((await fixture.open().read()).commitId, saved.commitId);
    });
  }

  for (final url in ['https:///path', 'http:relative', 'file:///path']) {
    test('reject $url before staging link or snapshot', () async {
      expect(() => DocumentImportService.prepareLink(url), throwsFormatException);
      expect(() => DocumentImportService.prepareBytes(Uint8List.fromList(bytes),
          fileName: 'capture.pdf', sourceUrl: 'https://example.invalid',
          effectiveUrl: url), throwsFormatException);
      expect((await fixture.open().read()).commitId, initial.commitId);
      expect(await fixture.root.list().map((FileSystemEntity f) => f.path).toList(),
          [fixture.state.path]);
    });
  }
}
