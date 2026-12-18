import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cruiseplanner/persistence/local_files.dart';
import 'package:cruiseplanner/persistence/local_persistence.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void rename(LocalDraft draft) {
  draft.cruises[0] = draft.cruises.first.copyWith(title: 'Changed');
}

Future<LocalSnapshot> combined(LocalPersistence store, StagedOriginal staged) =>
    store.commit(expectedRevision: 1, staged: [staged], change: (draft) {
      rename(draft);
      draft.records.add(document('new'));
      draft.cruises[0] = draft.cruises.first.copyWith(
        documentIds: [...draft.cruises.first.documentIds, 'new'],
      );
      draft.links.add({
        'id': 'link', 'cruise': 'root', 'owner': 'root',
        'document': 'new', 'action': 'link',
      });
      draft.receipts.add({
        'id': 'receipt', 'owner': 'root', 'item': 'share',
        'document': 'new', 'urlCommitted': true, 'pdfCommitted': true,
      });
      draft.documentPending.add({
        'id': 'publish', 'resource': 'new', 'remote': 'synthetic', 'epoch': 2,
        'revision': 2, 'operation': 'upload', 'attempt': 1, 'nextUtc': timestamp,
        'failure': 'timeout', 'uncertain': true, 'expectedHash': staged.hash,
      });
      draft.documentRemotes.add({
        'remote': 'synthetic', 'epoch': 2, 'revision': 1,
        'validator': '"example"', 'baseline': [document('a').toJson()],
      });
    });

class FullDisk extends LocalFiles {
  @override
  Future<void> writeNew(String path, Stream<List<int>> bytes) async {
    if (path.endsWith('documents.json')) {
      await super.writeNew(path, Stream.value([123]));
      throw const FileSystemException('No space left');
    }
    await super.writeNew(path, bytes);
  }
}

/// Change only the synthetic original at a named publication boundary.
class PublicationFault extends InterruptedFiles {
  PublicationFault(this.boundary, this.damage);

  final String boundary;
  final Future<void> Function() damage;

  @override
  Future<void> renameFile(String source, String destination) async {
    await super.renameFile(source, destination);
    final event = events.last;
    if (event == 'intent.json') {
      final envelope = jsonDecode(await File(destination).readAsString());
      if (envelope['data']['phase'] == boundary) await damage();
    } else if (event == boundary) {
      await damage();
    }
  }
}

void addReceipt(LocalDraft draft, {required String id, bool pdf = true}) {
  draft.receipts.add({
    'id': id, 'owner': 'root', 'item': 'share-$id',
    'document': pdf ? 'a' : null, 'urlCommitted': true, 'pdfCommitted': pdf,
  });
}

void main() {
  test('every mutation boundary reopens one complete pair and one receipt', () async {
    int? count;
    int? ready;
    for (var stop = 0; stop <= (count ?? 0); stop++) {
      final fixture = await Fixture.create();
      try {
        final first = await fixture.open().migrate(source);
        final staged = await fixture.open().stageOriginal(
            document('new'), Stream.value(content));
        final files = InterruptedFiles(stop);
        final work = combined(fixture.open(files), staged);
        if (stop == 0) {
          await work;
          count = files.events.length;
          ready = files.events.indexOf('intent.json',
              files.events.indexOf('intent.json') + 1) + 1;
          expect(ready, greaterThan(1));
          expect(files.events, containsAllInOrder([
            'original.pdf', 'previous.json', 'current.json', 'intent.json',
          ]));
        } else {
          await expectLater(work, throwsA(isA<FileSystemException>()));
        }

        final recovered = await fixture.open().read();
        final committed = stop == 0 || stop >= ready!;
        expect(recovered.revision, committed ? 2 : 1, reason: 'cut $stop');
        expect(recovered.cruises.single.title, committed ? 'Changed' : 'Local');
        expect(recovered.records, hasLength(committed ? 3 : 2));
        expect(recovered.documentState['receipts'], hasLength(committed ? 1 : 0));
        expect(recovered.cruiseState['links'], hasLength(committed ? 1 : 0));
        expect(recovered.cruiseState['migration'], first.cruiseState['migration']);
        if (committed) {
          expect(await fixture.original('new').readAsBytes(), content);
          expect(recovered.documentState['pending'].last['uncertain'], isTrue);
          expect(recovered.documentState['remotes'].single['validator'], '"example"');
          expect(recovered.cruiseState['revisions']['root'], 2);
          expect(recovered.documentState['documentRevision'], 2);
          await expectLater(combined(fixture.open(), staged), throwsStateError);
        } else {
          expect(await fixture.original('new').exists(), isFalse);
        }
        expect((await fixture.open().read()).commitId, recovered.commitId);
      } finally {
        await fixture.dispose();
      }
    }
  });

  late Fixture fixture;
  late LocalSnapshot first;
  group('confirmed generations', () {
    setUp(() async {
      fixture = await Fixture.create();
      first = await fixture.open().migrate(source);
    });
    tearDown(() => fixture.dispose());

    for (final damage in ['missing', 'short', 'wrong hash']) {
      test('reject $damage stage before ready and retain the confirmed pair', () async {
        final staged = await fixture.open().stageOriginal(
            document('new'), Stream.value(content));
        final file = fixture.stage(staged);
        final pointer = await fixture.technical('current').readAsBytes();
        final bytes = damage == 'short' ? [1] : [1, 3, 5, 8];
        Future<void> invalidate() async {
          if (damage == 'missing') {
            await file.delete();
          } else {
            await file.writeAsBytes(bytes);
          }
        }

        // The equal-length substitution happens after the inventory scan.
        final files = PublicationFault('preparing', invalidate);
        if (damage != 'wrong hash') await invalidate();
        await expectLater(combined(fixture.open(files), staged),
            throwsA(isA<FileSystemException>()));
        final intent = jsonDecode(await fixture.technical('intent').readAsString());
        expect(intent['data']['phase'], damage == 'wrong hash' ? 'preparing' : 'confirmed');
        expect(await fixture.technical('current').readAsBytes(), pointer);
        expect(await fixture.original('new').exists(), isFalse);
        if (damage != 'missing') expect(await file.readAsBytes(), bytes);
        final current = await fixture.open().read();
        expect(current.commitId, first.commitId);
        expect(current.documentState['receipts'], isEmpty);
        expect((await fixture.open().commit(expectedRevision: 1, change: rename)).revision, 2);
      });
    }

    for (final boundary in ['ready', 'previous.json', 'current.json']) {
      for (final corrupt in [false, true]) {
        test('unavailable original at $boundary, corrupt=$corrupt, resumes once', () async {
          final staged = await fixture.open().stageOriginal(
              document('new'), Stream.value(content));
          final switched = boundary == 'current.json';
          final beforeRename = boundary == 'ready';
          final file = beforeRename ? fixture.stage(staged) : fixture.original('new');
          final files = PublicationFault(boundary, () async {
            if (corrupt) {
              await file.writeAsBytes([1, 3, 5, 8]);
            } else {
              await file.delete();
            }
          });
          await expectLater(combined(fixture.open(files), staged),
              throwsA(isA<FileSystemException>()));
          final pending = await fixture.technical('intent').readAsString();
          final intent = jsonDecode(pending)['data'];
          expect(intent['phase'], 'ready');
          final target = intent['target']['current']['id'];
          final pointer = await fixture.technical('current').readAsBytes();
          final reader = fixture.open();
          final selected = await reader.read();
          expect(selected.publicationPending, isTrue);
          expect(selected.documentsAvailable, !switched);
          expect(selected.commitId, switched ? target : first.commitId);
          expect(selected.cruises.single.title, switched ? 'Changed' : 'Local');
          if (switched) {
            expect(() => selected.documentState, throwsStateError);
            expect(await fixture.stage(staged).exists(), isFalse);
          } else {
            expect(selected.documentState['receipts'], isEmpty);
            if (beforeRename) expect(await fixture.original('new').exists(), isFalse);
          }
          expect(await reader.withReader((view) async => view.commitId), selected.commitId);
          await expectLater(reader.commit(expectedRevision: selected.revision,
              change: (_) => fail('Cannot supersede ready intent')),
              throwsA(isA<FileSystemException>()));
          expect(await fixture.technical('current').readAsBytes(), pointer);
          expect(await fixture.technical('intent').readAsString(), pending);
          if (corrupt) expect(await file.readAsBytes(), [1, 3, 5, 8]);

          await file.writeAsBytes(content);
          for (var attempt = 0; attempt < 2; attempt++) {
            final recovered = await fixture.open().read();
            expect(recovered.publicationPending, isFalse);
            expect(recovered.commitId, target);
            expect(recovered.revision, 2);
            expect(recovered.documentState['receipts'].single['pdfCommitted'], isTrue);
            expect(await fixture.original('new').readAsBytes(), content);
          }
        });
      }
    }

    test('a verified destination can replace a consumed stage on replay', () async {
      final staged = await fixture.open().stageOriginal(
          document('new'), Stream.value(content));
      await fixture.put('new');
      await fixture.stage(staged).delete();
      final saved = await combined(fixture.open(), staged);
      final replay = await fixture.open().read();
      expect(replay.commitId, saved.commitId);
      expect(replay.documentState['receipts'].single['id'], 'receipt');
      expect(await fixture.original('new').readAsBytes(), content);
    });

    test('a missing stage cannot mask a corrupt committed pointer', () async {
      final staged = await fixture.open().stageOriginal(
          document('new'), Stream.value(content));
      final files = PublicationFault('ready', () async {
        await fixture.stage(staged).delete();
      });
      await expectLater(combined(fixture.open(files), staged),
          throwsA(isA<FileSystemException>()));
      await fixture.technical('current').writeAsString('{}');
      await expectLater(fixture.open().read(), throwsFormatException);
      expect(await fixture.generation(first.commitId).exists(), isTrue);
    });

    test('a new PDF receipt also rechecks an unstaged original after the switch', () async {
      await fixture.put('a');
      final files = PublicationFault('current.json', () async {
        await fixture.original('a').delete();
      });
      await expectLater(fixture.open(files).commit(expectedRevision: 1,
          change: (draft) => addReceipt(draft, id: 'pdf')),
          throwsA(isA<FileSystemException>()));
      final pending = await fixture.open().read();
      expect(pending.revision, 2);
      expect(pending.publicationPending, isTrue);
      expect(() => pending.documentState, throwsStateError);
      await fixture.put('a');
      final recovered = await fixture.open().read();
      expect(recovered.commitId, pending.commitId);
      expect(recovered.documentState['receipts'].single['id'], 'pdf');
    });

    test('new PDF receipts require verified bytes, URL-only receipts do not', () async {
      final store = fixture.open();
      await expectLater(store.commit(expectedRevision: 1,
          change: (draft) => addReceipt(draft, id: 'pdf')), throwsFormatException);
      final linked = await store.commit(expectedRevision: 1,
          change: (draft) => addReceipt(draft, id: 'link', pdf: false));
      expect(linked.documentState['receipts'].single['pdfCommitted'], isFalse);
      await fixture.put('a', [1, 3, 5, 8]);
      await expectLater(store.commit(expectedRevision: 2,
          change: (draft) => addReceipt(draft, id: 'pdf')), throwsFormatException);
      expect((await store.read()).commitId, linked.commitId);
    });

    test('historical PDF receipt survives later loss without authorizing another', () async {
      await fixture.put('a');
      final saved = await fixture.open().commit(expectedRevision: 1,
          change: (draft) => addReceipt(draft, id: 'original'));
      await fixture.original('a').delete();
      final later = await fixture.open().commit(expectedRevision: 2, change: rename);
      expect(later.documentState['inventory'].first['status'], 'missing');
      expect(later.documentState['receipts'], saved.documentState['receipts']);
      await expectLater(fixture.open().commit(expectedRevision: 3,
          change: (draft) => addReceipt(draft, id: 'another')), throwsFormatException);
      expect((await fixture.open().read()).commitId, later.commitId);
    });

    test('partial write preserves old head and does not poison the writer', () async {
      await expectLater(fixture.open(FullDisk()).commit(
          expectedRevision: 1, change: rename), throwsA(isA<FileSystemException>()));
      final store = fixture.open();
      expect((await store.read()).commitId, first.commitId);
      expect(await store.reclaim(), 0);
      expect((await store.commit(expectedRevision: 1, change: rename)).revision, 2);
    });

    test('two writers serialize, reject stale input and preserve unrelated edits', () async {
      final a = fixture.open();
      final b = fixture.open();
      final edit = a.commit(expectedRevision: 1, change: rename);
      void editDocument(LocalDraft draft) {
        draft.records[0] = draft.records.first.copyWith(title: 'Edited');
      }
      final stale = b.commit(expectedRevision: 1, change: editDocument);
      await expectLater(stale, throwsStateError);
      final saved = await edit;
      final merged = await b.commit(expectedRevision: saved.revision, change: editDocument);
      expect(merged.cruises.single.title, 'Changed');
      expect(merged.records.first.title, 'Edited');
      expect(merged.cruiseState['revisions']['root'], 2);
      expect(merged.documentState['documentRevision'], 3);
      expect(merged.documentState['pending'], first.documentState['pending']);
      expect(merged.cruises.single.route.last.deletedAtUtc, DateTime.parse(timestamp));
      expect(() => merged.cruiseState['cruises'].clear(), throwsUnsupportedError);
    });

    test('filtered records and malformed recovery rows cannot replace the pair', () async {
      for (final change in <void Function(LocalDraft)>[
        (draft) => draft.records.removeLast(),
        (draft) => draft.cruises.clear(),
        (draft) => draft.decisions.clear(),
        (draft) => draft.cruisePending.clear(),
        (draft) => draft.documentPending.clear(),
        (draft) => draft.documentPending.first['attempt'] = -1,
        (draft) => draft.documentPending.add(draft.documentPending.first),
        (draft) => draft.links.add({
          'id': 'bad', 'owner': 'absent', 'cruise': 'root',
          'document': 'a', 'action': 'link',
        }),
      ]) {
        await expectLater(fixture.open().commit(expectedRevision: 1, change: change),
            throwsFormatException);
        expect((await fixture.open().read()).commitId, first.commitId);
      }
    });

    for (final damage in ['current', 'previous', 'intent', 'missing pointer',
      'mixed', 'incomplete', 'previous file', 'reversed', 'partial restore']) {
      test('blocks recovery and migration on $damage', () async {
        final old = await fixture.technical('current').readAsBytes();
        final seal = await fixture.technical('intent').readAsBytes();
        final second = await fixture.open().commit(expectedRevision: 1, change: rename);
        switch (damage) {
          case 'mixed':
            await fixture.file(first.commitId, 'documents')
                .copy(fixture.file(second.commitId, 'documents').path);
          case 'incomplete':
            await fixture.file(second.commitId, 'cruises').delete();
          case 'previous file':
            await fixture.file(first.commitId, 'documents').writeAsString('{}');
          case 'missing pointer':
            await fixture.technical('current').delete();
          case 'reversed':
            await fixture.technical('current').writeAsBytes(old);
          case 'partial restore':
            await fixture.technical('current').writeAsBytes(old);
            await fixture.technical('intent').writeAsBytes(seal);
            await fixture.technical('previous').delete();
          default:
            await fixture.technical(damage).writeAsString('{}');
        }
        var accessed = false;
        await expectLater(fixture.open().migrate(() {
          accessed = true;
          return source();
        }), throwsA(anyOf(isA<FormatException>(), isA<FileSystemException>())));
        expect(accessed, isFalse);
        await expectLater(fixture.open().commit(expectedRevision: 2, change: rename),
            throwsA(anyOf(isA<FormatException>(), isA<FileSystemException>())));
        expect(await fixture.generation(first.commitId).exists(), isTrue);
        expect(await fixture.generation(second.commitId).exists(), isTrue);
      });
    }

    for (final domain in ['cruises', 'documents']) {
      for (final field in ['storageVersion', 'schemaVersion', 'revision', 'commitId']) {
        test('matching hashes cannot authorize $domain with invalid $field', () async {
          const pretty = JsonEncoder.withIndent('  ');
          String hash(String value) => sha256.convert(utf8.encode(value)).toString();
          final file = fixture.file(first.commitId, domain);
          final data = jsonDecode(await file.readAsString());
          data[field] = field == 'commitId' ? 'foreign' : 99;
          final text = pretty.convert(data);
          await file.writeAsString(text);
          final pointer = fixture.technical('current');
          final envelope = jsonDecode(await pointer.readAsString());
          envelope['data']['current']['$domain.json'] = hash(text);
          envelope['hash'] = hash(jsonEncode(envelope['data']));
          await pointer.writeAsString(pretty.convert(envelope));
          final seal = fixture.technical('intent');
          final confirmation = jsonDecode(await seal.readAsString());
          confirmation['data']['pointerHash'] = envelope['hash'];
          confirmation['hash'] = hash(jsonEncode(confirmation['data']));
          await seal.writeAsString(pretty.convert(confirmation));
          await expectLater(fixture.open().read(), throwsFormatException);
        });
      }
    }

    test('never replace a conflicting original', () async {
      final store = fixture.open();
      final staged = await store.stageOriginal(document('new'), Stream.value(content));
      await fixture.put('new', [9]);
      await expectLater(combined(store, staged), throwsFormatException);
      expect(await fixture.original('new').readAsBytes(), [9]);
      expect((await store.read()).commitId, first.commitId);
    });

    test('uncertain transfer protects its revision and exact per-cruise baseline', () async {
      final store = fixture.open();
      await store.commit(expectedRevision: 1, change: (draft) {
        draft.cruiseRemotes.add({
          'remote': 'synthetic', 'epoch': 1, 'cruise': 'root',
          'revision': 1, 'validator': '"v1"', 'baseline': first.cruiseState['cruises'],
        });
        draft.cruisePending.add({
          'id': 'operation', 'remote': 'synthetic', 'epoch': 1,
          'resource': 'root', 'revision': 1, 'operation': 'publish',
          'attempt': 1, 'nextUtc': timestamp, 'failure': 'timeout',
          'uncertain': true, 'expectedHash': sha256.convert(content).toString(),
        });
        rename(draft);
      });
      await store.commit(expectedRevision: 2, change: rename);
      expect(await fixture.open().reclaim(), 0);
      expect(await fixture.generation(first.commitId).exists(), isTrue);
      final current = await store.read();
      expect(current.cruiseState['remotes'].single['baseline'], first.cruiseState['cruises']);
      expect(current.cruiseState['pending'].last['uncertain'], isTrue);
      expect(current.cruises.single.title, 'Changed');
    });

    test('pins span writers and reclamation only removes positively identified files', () async {
      final store = fixture.open();
      final entered = Completer<void>();
      final release = Completer<void>();
      final reader = store.withReader((snapshot) async {
        entered.complete();
        await release.future;
        return snapshot.cruises.single.title;
      });
      await entered.future;
      final second = await store.commit(expectedRevision: 1, change: rename);
      final third = await store.commit(expectedRevision: 2, change: rename);
      expect(await fixture.open().reclaim(), 0);
      release.complete();
      expect(await reader, 'Local');
      final unknown = fixture.file(first.commitId, 'unknown');
      await unknown.writeAsString('keep');
      expect(await store.reclaim(), 0);
      expect(await unknown.readAsString(), 'keep');
      await unknown.delete();
      await fixture.put('other');
      await expectLater(fixture.open(InterruptedFiles(2)).reclaim(),
          throwsA(isA<FileSystemException>()));
      expect(await fixture.open().reclaim(), 1);
      expect(await store.reclaim(), 0);
      expect(await fixture.generation(first.commitId).exists(), isFalse);
      expect(await fixture.generation(second.commitId).exists(), isTrue);
      expect((await store.read()).commitId, third.commitId);
      expect(await fixture.original('other').readAsBytes(), content);
    });
  });
}
