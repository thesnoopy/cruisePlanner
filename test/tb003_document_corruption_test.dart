import 'dart:convert';

import 'package:cruiseplanner/models/documents/document_kind.dart';
import 'package:cruiseplanner/models/documents/document_record.dart';
import 'package:cruiseplanner/store/document_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'document_store_v1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final existing = _document(1);
  final tombstone = _document(2).copyWith(deleted: true);
  final incoming = _document(3);
  final second = _document(4);
  final valid = existing.toJson();
  final deleted = tombstone.toJson();

  final corrupt = <String, String>{
    'truncated JSON': '{"records":[${jsonEncode(valid)}',
    'present but blank value': ' \t\n',
    'array root': jsonEncode([valid]),
    'missing records collection': '{}',
    'non-list records': jsonEncode({'records': valid}),
    'only record has a blank ID': _payload([
      {...valid, 'id': ' '},
    ]),
    'non-object among records': _payload([valid, null]),
    'negative size among records': _payload([
      valid,
      {...deleted, 'byteSize': -1},
    ]),
    'invalid timestamp among records': _payload([
      valid,
      {...deleted, 'updatedAt': 'invalid'},
    ]),
    'duplicate ID with conflicting deletion flags': _payload([
      deleted,
      {...deleted, 'deleted': false},
    ]),
    'unreadable deletion flag': _payload([
      valid,
      {...deleted, 'deleted': 'indeterminate'},
    ]),
  };

  final mutations = <String, Future<void> Function(DocumentStore)>{
    'saveDocument': (store) => store.saveDocument(incoming),
    'saveDocuments': (store) => store.saveDocuments([incoming, second]),
  };

  for (final mutation in mutations.entries) {
    group('TB-003 ${mutation.key}', () {
      for (final sample in corrupt.entries) {
        test('rejects and preserves ${sample.key}', () async {
          final original = sample.value;
          final prefs = await _seed(original);

          // Both saves return Future<void>. Check the stored value even if
          // the mutation reports failure, before asserting rejection.
          Exception? rejection;
          try {
            await mutation.value(DocumentStore());
          } on Exception catch (error) {
            rejection = error;
          }

          await prefs.reload();
          expect(
            prefs.getString(_key),
            original,
            reason: 'TB-003: a save must preserve the exact corrupt input.',
          );
          expect(rejection, isNotNull, reason: 'The save reported success.');
        });
      }
    });
  }

  group('TB-003 controls', () {
    test('an absent preference allows the first save', () async {
      final prefs = await _seed(null);
      final store = DocumentStore();
      expect(await store.loadDocuments(includeDeleted: true), isEmpty);
      await store.saveDocument(incoming);
      await _expectStored(prefs, [incoming]);
    });

    test('an explicitly empty collection allows a batch save', () async {
      final prefs = await _seed('{"records":[]}');
      await DocumentStore().saveDocuments([incoming, second]);
      await _expectStored(prefs, [incoming, second]);
    });

    test('a batch updates and inserts while keeping a tombstone', () async {
      final prefs = await _seed(_payload([valid, deleted]));
      final edited = existing.copyWith(
        title: 'Updated title',
        updatedAt: DateTime.utc(2026, 2),
      );
      await DocumentStore().saveDocuments([edited, incoming]);
      await _expectStored(prefs, [edited, tombstone, incoming]);
    });

    test('records from before URL imports retain their metadata', () async {
      // The original writer (7d3b769) had no origin or URL snapshot fields.
      final legacy = existing.toJson()
        ..remove('origin')
        ..remove('sourceUrl')
        ..remove('snapshotStatus')
        ..remove('capturedAtUtc')
        ..remove('sourceDescription')
        ..remove('sourceHost');
      final prefs = await _seed(_payload([legacy]));
      await DocumentStore().saveDocument(incoming);
      await _expectStored(prefs, [existing, incoming]);
    });

    test('supported string values preserve size and deletion', () async {
      final legacy = {
        ...deleted,
        'byteSize': tombstone.byteSize.toString(),
        'deleted': 'True',
      };
      final prefs = await _seed(_payload([legacy]));
      await DocumentStore().saveDocument(incoming);
      await _expectStored(prefs, [tombstone, incoming]);
    });
  });
}

DocumentRecord _document(int number) {
  final id = '00000000-0000-4000-8000-00000000000$number';
  final bytes = utf8.encode('Synthetic TB-003 document $number');
  return DocumentRecord(
    id: id,
    kind: DocumentKind.unknown,
    title: 'Document $number',
    originalFileName: 'document-$number.txt',
    mimeType: 'text/plain',
    fileExtension: 'txt',
    localRelativePath: 'documents/$id/original.txt',
    byteSize: bytes.length,
    contentHash: sha256.convert(bytes).toString(),
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026, 1, 2),
    deleted: false,
  );
}

String _payload(List<Object?> records) => jsonEncode({'records': records});

Future<SharedPreferences> _seed(String? original) async {
  SharedPreferences.setMockInitialValues(<String, Object>{_key: ?original});
  final prefs = await SharedPreferences.getInstance();
  expect(prefs.getString(_key), original, reason: 'Invalid metadata fixture.');
  return prefs;
}

Future<void> _expectStored(
  SharedPreferences prefs,
  List<DocumentRecord> expected,
) async {
  await prefs.reload();
  final payload = jsonDecode(prefs.getString(_key)!) as Map<String, dynamic>;
  final records = expected.map((record) => record.toJson());
  expect(payload['records'], unorderedEquals(records));

  final reopened = DocumentStore();
  final all = await reopened.loadDocuments(includeDeleted: true);
  expect(all.map((record) => record.toJson()), unorderedEquals(records));
  final visible = await reopened.loadDocuments();
  expect(
    visible.map((record) => record.id),
    unorderedEquals(expected.where((r) => !r.deleted).map((r) => r.id)),
  );
}
