import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/documents/document_full_sync_execution_result.dart';
import 'package:cruiseplanner/models/documents/document_kind.dart';
import 'package:cruiseplanner/models/documents/document_record.dart';
import 'package:cruiseplanner/models/documents/document_sync_execution_result.dart';
import 'package:cruiseplanner/models/period.dart';
import 'package:cruiseplanner/models/route/sea_day_item.dart';
import 'package:cruiseplanner/models/ship.dart';
import 'package:cruiseplanner/services/documents/document_file_store.dart';
import 'package:cruiseplanner/services/documents/document_reference_cleanup_service.dart';
import 'package:cruiseplanner/services/documents/document_remote_store.dart';
import 'package:cruiseplanner/services/documents/document_sync_execution_service.dart';
import 'package:cruiseplanner/settings/webdav_settings.dart';
import 'package:cruiseplanner/store/cruise_store.dart';
import 'package:cruiseplanner/store/document_store.dart';
import 'package:cruiseplanner/sync/cruise_persistence_migration.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'document_store_v1';
const _metadata = '/sync/documents/metadata/documents.json';
final _upload = _record('local');
final _peer = _record('shared');
final _incoming = _record('remote');
final _deleted = _peer.copyWith(deleted: true, updatedAt: DateTime.utc(2025));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final row = _peer.toJson();
  final partial = _payload([_incoming.toJson(), null]);
  final invalid = <String, String>{
    'zero bytes': '',
    'null root': 'null',
    'scalar root': '42',
    'missing records': '{}',
    'null records': '{"records":null}',
    'object instead of list': jsonEncode({'records': row}),
    'only record invalid': _payload([{}]),
    'non-object after a valid record': partial,
    'bad row in a legacy list': jsonEncode([row, false]),
    'duplicate ID with conflicting flags': _payload([row, _deleted.toJson()]),
    'duplicate after ID normalization': _payload([
      row,
      {...row, 'id': ' ${_peer.id} '},
    ]),
    // FormatException can include a source excerpt in its description.
    'malformed JSON mentioning 404': '404 gateway error',
    'malformed JSON mentioning not found': 'not found in cache',
    'malformed JSON mentioning does not exist': 'index does not exist',
  };
  final badFields = <String, Object?>{
    'id': ' ',
    'title': '',
    'originalFileName': null,
    'mimeType': 3,
    'fileExtension': '',
    'localRelativePath': '../outside.txt',
    'contentHash': null,
    'createdAt': 'invalid',
    'updatedAt': null,
    'byteSize': -1,
    'deleted': 'indeterminate',
  };
  for (final field in badFields.entries) {
    invalid['invalid ${field.key}'] = _payload([
      _incoming.toJson(),
      {...row, field.key: field.value},
    ]);
  }
  for (final size in [1.5, 'many']) {
    invalid['invalid size $size'] = _payload([{...row, 'byteSize': size}]);
  }
  for (final flag in [null, 1, ' true ']) {
    invalid['invalid deletion flag "$flag"'] = _payload([
      {...row, 'deleted': flag},
    ]);
  }

  group('TB-003 RED - invalid analysis must block full sync', () {
    for (final sample in invalid.entries) {
      _blocked(sample.key, sample.value);
    }
    _blocked(
      'a transport error mentioning not found is not HTTP 404',
      _payload([row]),
      connectionError: const SocketException('Proxy route not found'),
    );
    _blocked(
      'a valid tombstone in a partial list cannot replace active local metadata',
      _payload([_deleted.toJson(), null]),
      local: [_peer],
    );
  });

  group('TB-003 RED - standalone phases must reject partial analysis', () {
    _blocked('phase 3 cannot import a surviving row', partial,
        phase: _Phase.transfer, local: []);
    _blocked('phase 4 cannot recover from a surviving match',
        _payload([row, null]),
        phase: _Phase.recovery, local: [_peer], missingFile: true);
    _blocked('phase 6 must report invalid analysis even with cleanup disabled',
        _payload([_deleted.toJson(), null]),
        phase: _Phase.cleanup, local: [_deleted]);
  });

  group('TB-003 RED - unsafe second read after valid analysis', () {
    for (final sample in <String, String?>{
      'empty response': '',
      'partial collection': _payload([
        row,
        {..._incoming.toJson(), 'title': ''},
      ]),
      'previously present metadata now returns 404': null,
    }.entries) {
      _rereadTests(sample.key, sample.value);
    }

    _scenario(
      'failed upload reread cannot leave a stale local deletion authorized',
      '{"records":[',
      (env) async {
        final result = await env.service.executeFullSync();
        expect(env.dav.reads, 2);
        expect(result.hasFailures, isTrue);
        expect(result.completedUploadDocumentIds, isEmpty);
        // The upload already fails today. The later local overwrite and
        // soft-delete acknowledgment are the regression under test.
        await env.expectPreserved(result.hasSuccessfulActions);
        expect(result.completedLocalSoftDeleteDocumentIds, isEmpty);
      },
      firstRead: _payload([_deleted.toJson()]),
      local: [_peer, _upload],
      remote: [_deleted],
    );
  });

  group('TB-003 GREEN - existing rejection paths', () {
    _blocked('truncated JSON', '{"records":[');
    _blocked('whitespace only', ' \t\n');
    for (final code in [401, 403, 500, 503]) {
      _blocked('HTTP $code', _payload([row]), status: code);
    }
    _blocked(
      'connection timeout',
      _payload([row]),
      connectionError: TimeoutException('Synthetic connection timeout'),
    );
    _blocked(
      'response interrupted before Content-Length',
      _payload([row]),
      interrupted: true,
    );
    _rereadTests('truncated JSON', '{"records":[');
    _rereadTests('HTTP 403', _payload([row]), status: 403);
  });

  group('TB-003 GREEN - valid input and compatibility', () {
    for (final sample in <String, String?>{
      'genuine initial HTTP 404': null,
      'empty records': _payload([]),
      'empty legacy list': '[]',
    }.entries) {
      _scenario(sample.key, sample.value, (env) async {
        final result = await env.service.executePhase3Actions();
        expect(result.hasFailures, isFalse, reason: result.analysisErrorMessage);
        expect(result.completedUploadDocumentIds, [_upload.id]);
        expect(env.dav.reads, 2);
        expect(env.dav.files[_remotePath(_upload)], _content(_upload.id));
        env.expectRemote([_upload]);
        await env.expectLocal([_upload]);
      }, remote: []);
    }

    _scenario('full sync transfers both ways and preserves a shared record',
        _payload([row, _incoming.toJson()]), (env) async {
      final result = await env.service.executeFullSync();
      expect(result.hasFailures, isFalse, reason: result.analysisErrorMessage);
      expect(result.completedUploadDocumentIds, [_upload.id]);
      expect(result.completedDownloadDocumentIds, [_incoming.id]);
      expect(result.completedHardDeleteDocumentIds, isEmpty);
      final expected = [_peer, _incoming, _upload];
      env.expectRemote(expected);
      await env.expectLocal(expected);
    }, local: [_peer, _upload]);

    // The original remote reader (4d1b325) also accepted a bare list.
    final legacy = _incoming.toJson()
      ..remove('origin')
      ..remove('sourceUrl')
      ..remove('sourceHost')
      ..remove('sourceDescription')
      ..remove('capturedAtUtc')
      ..remove('snapshotStatus')
      ..remove('deleted')
      ..['byteSize'] = _incoming.byteSize.toString();
    _scenario('legacy defaults and string flags survive a metadata rewrite',
        jsonEncode([
          legacy,
          {..._deleted.toJson(), 'deleted': 'TrUe'},
          {
            ..._upload.toJson(),
            'deleted': 'FALSE',
            'byteSize': _upload.byteSize.toDouble(),
          },
        ]), (env) async {
      final result = await env.service.executeFullSync();
      expect(result.hasFailures, isFalse, reason: result.analysisErrorMessage);
      expect(result.completedRemoteSoftDeleteDocumentIds, [_upload.id]);
      expect(result.completedDownloadDocumentIds, [_incoming.id]);
      expect(result.completedHardDeleteDocumentIds, isEmpty);
      final expected = [_incoming, _deleted, _upload.copyWith(deleted: true)];
      env.expectRemote(expected);
      await env.expectLocal(expected);
    }, local: [_deleted, _upload.copyWith(deleted: true)],
        remote: [_incoming, _deleted, _upload]);

    _scenario('phase 4 restores a missing original from valid metadata',
        _payload([row]), (env) async {
      final result = await env.service.executePhase4LocalFileRecoveries();
      expect(result.hasFailures, isFalse);
      expect(result.completedLocalFileRecoveryDocumentIds, [_peer.id]);
      expect(env.dav.effects, ['GET ${_remotePath(_peer)}']);
      await env.expectLocal([_peer]);
    }, local: [_peer], remote: [_peer], missingFile: true);

    _scenario(
      'a valid remote tombstone propagates locally without file removal',
      _payload([_deleted.toJson()]),
      (env) async {
        final result = await env.service.executeFullSync();
        expect(result.hasFailures, isFalse);
        expect(result.completedLocalSoftDeleteDocumentIds, [_peer.id]);
        expect(result.completedHardDeleteDocumentIds, isEmpty);
        expect(env.dav.effects, isEmpty);
        env.expectRemote([_deleted]);
        await env.expectLocal([_deleted]);
      },
      local: [_peer],
      remote: [_deleted],
    );

    _scenario('TB-004 standalone cleanup retains matching tombstones',
        _payload([_deleted.toJson()]), (env) async {
      final result = await env.service.executePhase6Cleanup();
      expect(result.hasFailures, isFalse);
      expect(result.completedHardDeleteDocumentIds, isEmpty);
      await env.expectPreserved(result.hasSuccessfulActions);
      await env.expectLocal([_deleted]);
    }, local: [_deleted], remote: [_deleted]);
  });

  group('TB-003 Stage B - strict remote fields', () {
    _blocked('missing kind', _payload([_peer.toJson()..remove('kind')]));
    for (final field in <String, Object>{
      'kind': 'unrecognized',
      'origin': 'unsupported',
      'snapshotStatus': 1,
      'capturedAtUtc': 'invalid',
      'createdAt': '2025-02-29T12:00:00Z',
      'updatedAt': '2024-01-01T10:60:00Z',
      'sourceUrl': false,
      'sourceHost': 3,
      'sourceDescription': [],
      'fileExtension': 'a/b',
      'id': '..',
      'localRelativePath': 'documents/..',
    }.entries) {
      _blocked('rejects invalid ${field.key}', _payload([
        _incoming.toJson(),
        {...row, field.key: field.value},
      ]));
    }

    final snapshot = _incoming.copyWith(
      origin: DocumentOrigin.urlImport,
      sourceUrl: 'https://example.invalid/synthetic',
      sourceHost: 'example.invalid',
      snapshotStatus: DocumentSnapshotStatus.available,
      capturedAtUtc: DateTime.utc(2024),
    );
    _scenario(
      'valid URL metadata survives transfer and rewrite',
      _payload([
        {...snapshot.toJson(), 'capturedAtUtc': '2024-01-01T02:00:00+02:00'},
      ]),
      (env) async {
        final result = await env.service.executePhase3Actions();
        expect(result.hasFailures, isFalse);
        env.expectRemote([snapshot, _upload]);
        await env.expectLocal([snapshot, _upload]);
      },
      remote: [snapshot],
    );
  });

  group('P03 document metadata integrity', () {
    Future<void> checkLocalSave(
      String original,
      Future<void> Function(DocumentStore) save,
    ) async {
      SharedPreferences.setMockInitialValues({_key: original});
      final prefs = await SharedPreferences.getInstance();
      var rejected = false;
      try {
        await save(DocumentStore());
      } on FormatException {
        rejected = true;
      }
      await prefs.reload();
      expect({
        'rejected': rejected,
        'metadata intact': prefs.getString(_key) == original,
      }, {'rejected': true, 'metadata intact': true});
    }

    final link = _peer.copyWith(
      origin: DocumentOrigin.urlImport,
      sourceUrl: _sourceUrl,
      snapshotStatus: DocumentSnapshotStatus.linkOnly,
    );
    for (final (field, value) in <(String, Object?)>[
      ('kind', 'unsupported'),
      ('origin', 'unsupported'),
      ('snapshotStatus', 'unsupported'),
      ('sourceUrl', false),
      ('sourceDescription', 42),
      ('capturedAtUtc', 'invalid'),
      ('updatedAt', '2025-02-29T12:00:00Z'),
      ('contentHash', 'abcdef'),
    ]) {
      test('invalid local $field blocks an unrelated save', () async {
        final original = _payload([
          _incoming.toJson(),
          {...link.toJson(), 'deleted': true, field: value},
        ]);
        await checkLocalSave(original, (store) => store.saveDocument(_upload));
      });
    }

    final invalidHash = 'g${_peer.contentHash.substring(1)}';
    _blocked(
      'a non-hex SHA-256 cannot authorize a transfer',
      _payload([_peer.copyWith(contentHash: invalidHash).toJson()]),
    );
    _blocked(
      'a link-only record requires its source URL',
      _payload([link.copyWith(clearSourceUrl: true).toJson()]),
    );

    for (final (name, record) in [
      ('negative size', _incoming.copyWith(byteSize: -1)),
      ('invalid hash', _incoming.copyWith(contentHash: invalidHash)),
      ('empty title', _incoming.copyWith(title: ' ')),
      ('unsupported URL scheme', link.copyWith(sourceUrl: 'file:///local')),
    ]) {
      test('local batch rejects $name before replacing metadata', () async {
        final original = _payload([_upload.toJson()]);
        await checkLocalSave(
          original,
          (store) => store.saveDocuments([_upload.copyWith(title: 'Edited'), record]),
        );
      });
    }

    _scenario(
      'a remote write rejects an invalid size before directory creation',
      _payload([row]),
      (env) async {
        final store = DocumentRemoteStore(env.dav.settings);
        await expectLater(
          store.writeDocuments([_peer, _incoming.copyWith(byteSize: -1)]),
          throwsFormatException,
        );
        await env.expectPreserved(false);
      },
    );
  });

  group('TB-003 Stage B - presence and transport boundaries', () {
    for (final description in ['error 404', 'route does not exist']) {
      _blocked(
        'no HTTP status in socket failure "$description"',
        _payload([row]),
        connectionError: SocketException(description),
      );
    }
    _scenario('initial HTTP 404 retains absence in analysis', null, (env) async {
      final result = await env.service.executePhase6Cleanup();
      expect(result.hasFailures, isFalse);
      expect(
        result.analysis!.metadataReconciliation.remoteMetadataPresent,
        isFalse,
      );
      await env.expectPreserved(result.hasSuccessfulActions);
    }, local: [], remote: []);

    _scenario(
      'an existing empty resource cannot be recreated after HTTP 404',
      null,
      (env) async {
        final result = await env.service.executePhase3Actions();
        expect(env.dav.reads, 2);
        expect(
          result.analysis!.metadataReconciliation.remoteMetadataPresent,
          isTrue,
        );
        expect(result.planInvalidated, isTrue);
        expect(result.failures.single.documentId, _upload.id);
        await env.expectPreserved(result.hasSuccessfulActions);
      },
      firstRead: _payload([]),
      remote: [],
    );
  });

  group('TB-003 Stage B - invalidation across actions and phases', () {
    for (final response in <String, String>{
      'malformed metadata': '{"records":[',
      'missing analyzed record': _payload([row]),
      'changed analyzed record': _payload([
        _deleted.toJson(),
        _incoming.toJson(),
      ]),
      'upload ID now present': _payload([
        row,
        _incoming.toJson(),
        _upload.toJson(),
      ]),
    }.entries) {
      _scenario(
        '${response.key} blocks downloads and all later phases',
        response.value,
        (env) async {
          final result = await env.service.executeFullSync();
          expect(env.dav.reads, 2);
          expect(result.phase3Result!.planInvalidated, isTrue);
          expect(
            result.failures.single.action,
            DocumentSyncExecutionAction.upload,
          );
          expect(result.executedPhases, [
            DocumentSyncExecutionPhase.phase3UploadDownload,
          ]);
          expect(result.phase4Result, isNull);
          expect(result.phase5Result, isNull);
          expect(result.phase6Result, isNull);
          await env.expectPreserved(result.hasSuccessfulActions);
        },
        firstRead: _payload([row, _incoming.toJson()]),
        local: [_deleted, _upload],
      );
    }

    final incomingDeletion = _upload.copyWith(deleted: true);
    _scenario(
      'a failed phase 5 reread retains earlier download and local soft delete',
      '{"records":[',
      (env) async {
        final result = await env.service.executeFullSync();
        expect(env.dav.reads, 2);
        expect(result.hasFailures, isTrue);
        expect(result.hasSuccessfulActions, isTrue);
        expect(result.completedDownloadDocumentIds, [_incoming.id]);
        expect(result.completedLocalSoftDeleteDocumentIds, [_upload.id]);
        expect(result.completedRemoteSoftDeleteDocumentIds, isEmpty);
        expect(result.completedHardDeleteDocumentIds, isEmpty);
        expect(result.phase5Result!.planInvalidated, isTrue);
        expect(result.failures.single.documentId, _peer.id);
        expect(result.phase6Result, isNull);
        expect(
          result.executedPhases.last,
          DocumentSyncExecutionPhase.phase5SoftDeletePropagation,
        );
        expect(env.dav.effects, ['GET ${_remotePath(_incoming)}']);
        expect(env.dav.metadata, env.remoteBefore);
        expect(env.dav.files, env.remoteFilesBefore);
        await env.expectLocal([_deleted, incomingDeletion, _incoming]);
      },
      firstRead: _payload([row, incomingDeletion.toJson(), _incoming.toJson()]),
      local: [_deleted, _upload],
      remote: [_peer, _upload, _incoming],
    );

    for (final incomplete in [true, false]) {
      _scenario(
        'phase 5 protects confirmed uploads with incomplete reread=$incomplete',
        _payload([row]),
        (env) async {
          if (incomplete) env.dav.thirdReadOverride = _payload([row]);
          final result = await env.service.executeFullSync();
          expect(env.dav.reads, 3);
          expect(result.completedUploadDocumentIds, [_upload.id]);
          expect(result.hasFailures, incomplete);
          expect(result.phase5Result!.planInvalidated, incomplete);
          expect(
            result.completedRemoteSoftDeleteDocumentIds,
            incomplete ? isEmpty : equals([_peer.id]),
          );
          expect(
            env.dav.effects.where((op) => op == 'PUT $_metadata'),
            hasLength(incomplete ? 1 : 2),
          );
          env.expectRemote([incomplete ? _peer : _deleted, _upload]);
          await env.expectLocal([_deleted, _upload]);
        },
        local: [_deleted, _upload],
        remote: [_peer],
      );
    }
  });

  group('P03.5 - document identity and original paths', () {
    final foreign = _incoming.copyWith(
      localRelativePath: _peer.localRelativePath,
    );
    final collision = _payload([_peer.toJson(), foreign.toJson()]);

    _blocked(
      'A01 download cannot overwrite another local original',
      collision,
      local: [_peer],
    );
    _blocked(
      'A02 two remote IDs cannot populate the same path on an empty device',
      collision,
      local: [],
    );
    _scenario(
      'A03 a foreign path is invalid even without its owner in either index',
      _payload([foreign.toJson()]),
      (env) async {
        // The unindexed original must survive even without a duplicate row.
        expect(env.filesBefore, {
          _peer.localRelativePath: utf8.encode(_content(_peer.id)),
        });
        final result = await env.service.executeFullSync();
        await env.expectPreserved(result.hasSuccessfulActions);
        expect(result.hasAnalysisError, isTrue);
        expect(result.executedPhases, isEmpty);
      },
      local: [],
      localOriginals: [_peer],
      remote: [_incoming],
    );
    _blocked(
      'A04 a declared txt original cannot be downloaded as original.pdf',
      _payload([
        {
          ..._incoming.toJson(),
          'localRelativePath': 'documents/remote/original.pdf',
        },
      ]),
      local: [],
    );
    _blocked(
      'A05 a relative path outside documents cannot authorize a download',
      _payload([
        {
          ..._incoming.toJson(),
          'localRelativePath': 'archive/remote/original.txt',
        },
      ]),
      local: [],
    );
    for (final indexed in [true, false]) {
      _scenario(
        'A06 upload cannot publish another original (owner indexed=$indexed)',
        _payload([if (indexed) row]),
        (env) async {
          expect(env.filesBefore, {
            _peer.localRelativePath: utf8.encode(_content(_peer.id)),
            _upload.localRelativePath: utf8.encode(_content(_upload.id)),
          });
          final result = await env.service.executeFullSync();
          await env.expectPreserved(result.hasSuccessfulActions);
          expect(result.hasAnalysisError, isTrue);
          expect(result.executedPhases, isEmpty);
        },
        local: [
          if (indexed) _peer,
          _upload.copyWith(localRelativePath: _peer.localRelativePath),
        ],
        localOriginals: [_peer, _upload],
        remote: [if (indexed) _peer],
      );
    }

    // Keep every known row unchanged. A new, unrelated ID must not bypass
    // validation just because the reread allows concurrent additions.
    final addition = _record('added').copyWith(
      localRelativePath: _peer.localRelativePath,
    );
    for (final upload in [true, false]) {
      final action = upload
          ? DocumentSyncExecutionAction.upload
          : DocumentSyncExecutionAction.remoteSoftDeletePropagation;
      final known = [row, if (upload) _incoming.toJson()];
      _scenario(
        'A07 a foreign path added on reread invalidates ${action.name}',
        _payload([...known, addition.toJson()]),
        (env) async {
          final result = await env.service.executeFullSync();
          expect(result.hasAnalysisError, isFalse);
          expect(env.dav.reads, 2);
          await env.expectPreserved(result.hasSuccessfulActions);
          final phase = upload ? result.phase3Result! : result.phase5Result!;
          expect(phase.planInvalidated, isTrue);
          expect(phase.failures.single.action, action);
          expect(
            phase.failures.single.documentId,
            upload ? _upload.id : _peer.id,
          );
          if (upload) {
            expect(result.phase4Result, isNull);
            expect(result.phase5Result, isNull);
          }
          expect(result.phase6Result, isNull);
        },
        firstRead: _payload(known),
        local: upload ? [_peer, _upload] : [_deleted],
        remote: [_peer, if (upload) _incoming, addition],
      );
    }

    _blocked(
      'A08 one misassigned row blocks an otherwise valid bidirectional sync',
      _payload([
        _incoming.toJson(),
        {...row, 'localRelativePath': 'documents/absent/original.txt'},
      ]),
      local: [_upload],
    );
    _blocked(
      'A09 a foreign path in a tombstone cannot replace active local metadata',
      _payload([
        {..._deleted.toJson(), 'localRelativePath': _incoming.localRelativePath},
      ]),
      local: [_peer],
    );
    _scenario(
      'A09 a misassigned local tombstone cannot propagate remotely',
      _payload([row]),
      (env) async {
        final result = await env.service.executeFullSync();
        await env.expectPreserved(result.hasSuccessfulActions);
        expect(result.hasAnalysisError, isTrue);
        expect(result.executedPhases, isEmpty);
      },
      local: [_deleted.copyWith(localRelativePath: _incoming.localRelativePath)],
      localOriginals: [_peer, _incoming],
      remote: [_peer],
    );
    _blocked(
      'A03 standalone recovery cannot rely on a misassigned remote path',
      _payload([foreign.toJson()]),
      local: [_incoming],
      missingFile: true,
      phase: _Phase.recovery,
    );
  });

  group('P03.5 - compatibility controls', () {
    final added = _record('added');
    _scenario(
      'a valid unrelated addition on reread survives an upload',
      _payload([row, added.toJson()]),
      (env) async {
        final result = await env.service.executeFullSync();
        expect(result.hasFailures, isFalse, reason: result.analysisErrorMessage);
        expect(env.dav.reads, 2);
        expect(result.completedUploadDocumentIds, [_upload.id]);
        expect(result.completedDownloadDocumentIds, isEmpty);
        env.expectRemote([_peer, added, _upload]);
        await env.expectLocal([_peer, _upload]);
      },
      firstRead: _payload([row]),
      local: [_peer, _upload],
      remote: [_peer, added],
    );

    final legacy = _record('1762600000000');
    final legacyRow = legacy.toJson()
      ..remove('origin')
      ..remove('snapshotStatus')
      ..remove('capturedAtUtc')
      ..remove('sourceUrl')
      ..remove('sourceHost')
      ..remove('sourceDescription')
      ..remove('deleted')
      ..['localRelativePath'] = r' documents\1762600000000\original.txt ';
    _scenario(
      'legacy separators and non-UUID identity survive download and rewrite',
      jsonEncode([legacyRow]),
      (env) async {
        expect(
          env.files.buildRelativePath(' ${legacy.id} ', ' .TXT '),
          legacy.localRelativePath,
        );
        final result = await env.service.executeFullSync();
        expect(result.hasFailures, isFalse, reason: result.analysisErrorMessage);
        expect(result.completedDownloadDocumentIds, [legacy.id]);
        expect(result.completedUploadDocumentIds, [_upload.id]);
        env.expectRemote([legacy, _upload]);
        await env.expectLocal([legacy, _upload]);
      },
      remote: [legacy],
    );

    final link = _record('link-only').copyWith(
      origin: DocumentOrigin.urlImport,
      sourceUrl: _sourceUrl,
      sourceHost: 'example.invalid',
      sourceDescription: _sourceUrl,
      snapshotStatus: DocumentSnapshotStatus.linkOnly,
    );
    final pdf = _record('snapshot').copyWith(
      kind: DocumentKind.pdf,
      originalFileName: 'snapshot.pdf',
      mimeType: 'application/pdf',
      fileExtension: 'pdf',
      localRelativePath: 'documents/snapshot/original.pdf',
      origin: DocumentOrigin.urlImport,
      sourceUrl: _sourceUrl,
      sourceHost: 'example.invalid',
      snapshotStatus: DocumentSnapshotStatus.available,
      capturedAtUtc: DateTime.utc(2024),
    );
    _scenario(
      'link-only upload and PDF snapshot download keep distinct originals',
      _payload([pdf.toJson()]),
      (env) async {
        final result = await env.service.executeFullSync();
        expect(result.hasFailures, isFalse, reason: result.analysisErrorMessage);
        expect(result.completedUploadDocumentIds, [link.id]);
        expect(result.completedDownloadDocumentIds, [pdf.id]);
        expect(result.completedHardDeleteDocumentIds, isEmpty);
        env.expectRemote([link, pdf]);
        await env.expectLocal([link, pdf]);
      },
      local: [link],
      remote: [pdf],
    );

    _scenario(
      'a cruise and sea day share one original without duplicate transfers',
      _payload([row]),
      (env) async {
        final date = DateTime.utc(2026, 1, 1);
        final cruise = Cruise(
          id: 'owner',
          title: 'Synthetic cruise',
          ship: const Ship(name: 'Test ship'),
          period: Period(start: date, end: DateTime.utc(2026, 1, 7)),
          documentIds: [_peer.id],
          route: [
            SeaDayItem(id: 'day', date: date, documentIds: [_peer.id]),
          ],
        );
        final prefs = await SharedPreferences.getInstance();
        final payload = jsonEncode(cruiseStoragePayload([cruise]));
        await prefs.setString('cruises_json_v3', payload);
        final store = CruiseStore();
        addTearDown(store.dispose);
        final references = DocumentReferenceCleanupService(cruiseStore: store);
        expect(await references.countDocumentReferences(_peer.id), 2);
        final result = await env.service.executeFullSync();
        expect(result.hasFailures, isFalse, reason: result.analysisErrorMessage);
        await env.expectPreserved(result.hasSuccessfulActions);
        expect(prefs.getString('cruises_json_v3'), payload);
        expect(await references.countDocumentReferences(_peer.id), 2);
        await env.expectLocal([_peer]);
      },
      local: [_peer],
      remote: [_peer],
    );

    _scenario(
      'P03.1 duplicate local ID blocks sync before publication',
      _payload([]),
      (env) async {
        final result = await env.service.executeFullSync();
        expect(result.hasAnalysisError, isTrue);
        expect(result.executedPhases, isEmpty);
        await env.expectPreserved(result.hasSuccessfulActions);
      },
      local: [_peer, _deleted],
      localOriginals: [_peer],
      remote: [],
    );
  });

  group('P03.5 - validation at read and write boundaries', () {
    final foreign = _incoming.copyWith(
      localRelativePath: _peer.localRelativePath,
    );
    _blocked(
      'the source filename contradicts an otherwise consistent extension',
      _payload([{...row, 'originalFileName': 'guide.pdf'}]),
    );
    _blocked(
      'path comparison preserves the exact case of the ID',
      _payload([{...row, 'id': 'Shared'}]),
    );
    _blocked(
      'an ID cannot introduce another directory even in a matching path',
      _payload([_record('parent/child').toJson()]),
    );

    _scenario(
      'a corrupt local tombstone blocks an unrelated save',
      _payload([row]),
      (env) async {
        await expectLater(
          DocumentStore().saveDocument(_upload),
          throwsFormatException,
        );
        await env.expectPreserved(false);
      },
      local: [_peer, foreign.copyWith(deleted: true)],
      localOriginals: [_peer],
    );
    _scenario(
      'a new local record cannot claim an original without local metadata',
      _payload([row]),
      (env) async {
        await expectLater(
          DocumentStore().saveDocument(foreign),
          throwsFormatException,
        );
        await env.expectPreserved(false);
      },
      localOriginals: [_upload, _peer],
    );
    _scenario(
      'a mixed local batch cannot persist a valid subset',
      _payload([row]),
      (env) async {
        await expectLater(
          DocumentStore().saveDocuments([_peer, foreign]),
          throwsFormatException,
        );
        await env.expectPreserved(false);
      },
    );
    _scenario(
      'a later row cannot mask an invalid local batch entry',
      _payload([row]),
      (env) async {
        await expectLater(
          DocumentStore().saveDocuments([foreign, _incoming]),
          throwsFormatException,
        );
        await env.expectPreserved(false);
      },
    );
    _scenario(
      'a remote write rejects an invalid tombstone before directory creation',
      _payload([row]),
      (env) async {
        final store = DocumentRemoteStore(env.dav.settings);
        await expectLater(
          store.writeDocuments([_peer, foreign.copyWith(deleted: true)]),
          throwsFormatException,
        );
        expect(env.dav.reads, 0);
        await env.expectPreserved(false);
      },
    );
    _scenario(
      'remote writes reject duplicate IDs after whitespace normalization',
      _payload([row]),
      (env) async {
        final store = DocumentRemoteStore(env.dav.settings);
        await expectLater(
          store.writeDocuments([_peer, _deleted.copyWith(id: ' shared ')]),
          throwsFormatException,
        );
        await env.expectPreserved(false);
      },
    );
    test('mixed-case IDs, normalized extensions and extensionless sources', () {
      final records = DocumentRecord.decodeCollection([
        {
          ...row,
          'id': ' Guide-42 ',
          'fileExtension': ' .TXT ',
          'originalFileName': 'Notes.TXT',
          'localRelativePath': r' documents\Guide-42\original.txt ',
        },
        {
          ...row,
          'originalFileName': 'README',
          'fileExtension': 'bin',
          'localRelativePath': 'documents/shared/original.bin',
        },
      ]);
      expect(records.keys, ['Guide-42', 'shared']);
      expect(
        records['Guide-42']!.localRelativePath,
        'documents/Guide-42/original.txt',
      );
      expect(records['shared']!.originalFileName, 'README');
    });
  });
}

enum _Phase { full, transfer, recovery, cleanup }

void _blocked(
  String name,
  String metadata, {
  _Phase phase = _Phase.full,
  List<DocumentRecord>? local,
  bool missingFile = false,
  int? status,
  Exception? connectionError,
  bool interrupted = false,
}) {
  _scenario(name, metadata, (env) async {
    if (phase == _Phase.full) {
      final result = await env.service.executeFullSync();
      await env.expectPreserved(result.hasSuccessfulActions);
      expect(result.hasAnalysisError, isTrue);
      expect(result.analysis, isNull);
      expect(result.executedPhases, isEmpty);
    } else {
      final result = switch (phase) {
        _Phase.transfer => await env.service.executePhase3Actions(),
        _Phase.recovery => await env.service.executePhase4LocalFileRecoveries(),
        _Phase.cleanup => await env.service.executePhase6Cleanup(),
        _Phase.full => throw StateError('Expected a standalone phase'),
      };
      await env.expectPreserved(result.hasSuccessfulActions);
      expect(result.hasAnalysisError, isTrue);
      expect(result.analysis, isNull);
    }
    expect(env.dav.reads, connectionError == null ? 1 : 0);
    expect(env.dav.injectedErrors, connectionError == null ? 0 : 1);
  }, local: local, missingFile: missingFile, status: status,
      connectionError: connectionError, interrupted: interrupted);
}

void _rereadTests(String name, String? metadata, {int? status}) {
  for (final upload in [true, false]) {
    final action = upload
        ? DocumentSyncExecutionAction.upload
        : DocumentSyncExecutionAction.remoteSoftDeletePropagation;
    _scenario('${action.name} - $name', metadata, (env) async {
      // No other work is pending. A rejected reread must fail this action.
      final DocumentSyncExecutionResult phase;
      if (upload) {
        phase = await env.service.executePhase3Actions();
      } else {
        final full = await env.service.executeFullSync();
        expect(full.hasAnalysisError, isFalse);
        phase = full.phase5Result!;
        expect(full.completedHardDeleteDocumentIds, isEmpty);
      }
      expect(env.dav.reads, 2, reason: 'Must reach the commit-time GET.');
      expect(phase.hasAnalysisError, isFalse);
      await env.expectPreserved(phase.hasSuccessfulActions);
      expect(phase.failures.single.action, action);
      expect(phase.failures.single.documentId, upload ? _upload.id : _peer.id);
    }, local: [upload ? _peer : _deleted, _incoming, if (upload) _upload],
        firstRead: _payload([_peer.toJson(), _incoming.toJson()]),
        status: status);
  }
}

const _sourceUrl = 'https://example.invalid/synthetic';
String _content(String id) => switch (id) {
  'link-only' => '$_sourceUrl\n',
  'snapshot' => '%PDF-1.4\n% Synthetic snapshot\n%%EOF\n',
  _ => 'Synthetic TB-003 file $id',
};
String _remotePath(DocumentRecord r) =>
    '/sync/documents/files/${r.id}/original.${r.fileExtension}';
String _payload(List<Object?> rows) => jsonEncode({'records': rows});

DocumentRecord _record(String id) {
  final bytes = utf8.encode(_content(id));
  return DocumentRecord(
    id: id,
    kind: DocumentKind.unknown,
    title: 'Test $id',
    originalFileName: '$id.txt',
    mimeType: 'text/plain',
    fileExtension: 'txt',
    localRelativePath: 'documents/$id/original.txt',
    byteSize: bytes.length,
    contentHash: sha256.convert(bytes).toString(),
    createdAt: DateTime.utc(2024),
    updatedAt: DateTime.utc(2024, 2),
    deleted: false,
  );
}

void _scenario(
  String name,
  String? metadata,
  Future<void> Function(_Fixture) check, {
  List<DocumentRecord>? local,
  List<DocumentRecord>? remote,
  List<DocumentRecord>? localOriginals,
  bool missingFile = false,
  String? firstRead,
  int? status,
  Exception? connectionError,
  bool interrupted = false,
}) {
  test(name, () async {
    final records = local ?? [_upload];
    final original = _payload(records.map((r) => r.toJson()).toList());
    SharedPreferences.setMockInitialValues({_key: original});
    final directory = await Directory.current.createTemp('tb003-remote-');
    addTearDown(() async {
      await directory.delete(recursive: true);
    });
    final files = _Files(directory);
    if (!missingFile) {
      // Seed the actual originals independently of any corrupt metadata.
      for (final record in localOriginals ?? records) {
        final file = await files.resolveAbsoluteFile(record.localRelativePath);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(utf8.encode(_content(record.id)));
      }
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dav = _Dav(
      server,
      metadata,
      firstRead: firstRead,
      status: status,
      connectionError: connectionError,
      interrupted: interrupted,
    );
    final requests = server.listen(dav.handle);
    addTearDown(() async {
      dav.closeClients();
      await server.close(force: true);
      await requests.cancel();
    });
    for (final record in remote ?? [_peer, _incoming]) {
      dav.originals[_remotePath(record)] = utf8.encode(_content(record.id));
    }
    final fixture = _Fixture(dav, files, original, await files.snapshotBytes());
    await HttpOverrides.runWithHttpOverrides(() => check(fixture), dav);
  });
}

class _Fixture {
  _Fixture(this.dav, this.files, this.localBefore, this.filesBefore)
      : remoteBefore = dav.metadata,
        remoteBytesBefore = {
          for (final entry in dav.originals.entries)
            entry.key: List<int>.of(entry.value),
        },
        remoteFilesBefore = Map.of(dav.files);

  final _Dav dav;
  final _Files files;
  final String localBefore;
  final Map<String, List<int>> filesBefore;
  final Map<String, List<int>> remoteBytesBefore;
  final String? remoteBefore;
  final Map<String, String> remoteFilesBefore;

  late final service = DocumentSyncExecutionService(
    documentStore: DocumentStore(),
    documentFileStore: files,
    remoteStore: DocumentRemoteStore(dav.settings),
  );

  Future<void> expectPreserved(bool acknowledged) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    // Report attempted transfers and acknowledgments alongside actual state.
    expect({
      'operations after metadata GET': dav.effects,
      'remote metadata preserved': dav.metadata == remoteBefore,
      'remote originals': dav.files,
      'remote bytes by path': dav.originals,
      'local metadata preserved': prefs.getString(_key) == localBefore,
      'local originals': await files.snapshotBytes(),
      'any completed action': acknowledged,
    }, {
      'operations after metadata GET': [],
      'remote metadata preserved': true,
      'remote originals': remoteFilesBefore,
      'remote bytes by path': remoteBytesBefore,
      'local metadata preserved': true,
      'local originals': filesBefore,
      'any completed action': false,
    });
  }

  void expectRemote(List<DocumentRecord> expected) {
    final decoded = jsonDecode(dav.metadata!) as Map<String, dynamic>;
    expect(decoded['records'], unorderedEquals(expected.map((r) => r.toJson())));
    expect(dav.files, {for (final r in expected) _remotePath(r): _content(r.id)});
  }

  Future<void> expectLocal(List<DocumentRecord> expected) async {
    await (await SharedPreferences.getInstance()).reload();
    final store = DocumentStore();
    final all = await store.loadDocuments(includeDeleted: true);
    expect(
      all.map((r) => r.toJson()),
      unorderedEquals(expected.map((r) => r.toJson())),
    );
    expect(
      (await store.loadDocuments()).map((r) => r.id),
      unorderedEquals(expected.where((r) => !r.deleted).map((r) => r.id)),
    );
    expect(await files.snapshot(), {for (final r in expected) r.id: _content(r.id)});
    expect(await files.snapshotBytes(), {
      for (final r in expected) r.localRelativePath: utf8.encode(_content(r.id)),
    });
  }
}

class _Files extends DocumentFileStore {
  _Files(this.directory);

  final Directory directory;

  @override
  Future<File> resolveAbsoluteFile(String relativePath) async {
    // Mirror DocumentFileStore with the temporary application directory.
    // Allow wrong document paths inside it so the real IO effects are visible.
    final path = p.join(
      directory.path,
      relativePath.trim().replaceAll('/', p.separator),
    );
    if (!p.isWithin(directory.path, p.normalize(path))) {
      throw StateError('File outside the isolated test directory.');
    }
    return File(path);
  }

  Future<Map<String, List<int>>> snapshotBytes() async {
    final result = <String, List<int>>{};
    final entries = directory.list(recursive: true, followLinks: false);
    await for (final file in entries) {
      if (file is File) {
        final relative = p.relative(file.path, from: directory.path);
        result[relative.replaceAll(p.separator, '/')] = await file.readAsBytes();
      }
    }
    return result;
  }

  // Retain the original ID-based text assertion for successful transfers.
  Future<Map<String, String>> snapshot() async => {
    for (final entry in (await snapshotBytes()).entries)
      p.posix.basename(p.posix.dirname(entry.key)): utf8.decode(entry.value),
  };
}

// Keep the real DocumentRemoteStore decoder, WebDAV exceptions and writes.
// Only this test's loopback server is reachable, as in cruise_location_webdav_test.
class _Dav extends HttpOverrides {
  _Dav(
    this.server,
    this.metadata, {
    this.firstRead,
    this.status,
    this.connectionError,
    required this.interrupted,
  });

  final HttpServer server;
  String? metadata;
  String? thirdReadOverride;
  final String? firstRead;
  final int? status;
  final Exception? connectionError;
  final bool interrupted;
  final originals = <String, List<int>>{};
  Map<String, String> get files => {
    for (final entry in originals.entries) entry.key: utf8.decode(entry.value),
  };
  final effects = <String>[];
  final _clients = <HttpClient>[];
  int reads = 0;
  int injectedErrors = 0;

  WebDavSettings get settings => WebDavSettings(
    baseUrl: 'http://127.0.0.1:${server.port}',
    username: 'synthetic',
    password: 'unused',
    remotePath: '/sync',
  );

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, host, port) {
      if (uri.scheme != 'http' || uri.host != '127.0.0.1' ||
          uri.port != server.port || host != null || port != null) {
        throw StateError('Only the isolated WebDAV fixture is allowed.');
      }
      final error = connectionError;
      if (error != null && injectedErrors == 0) {
        injectedErrors++;
        return Future<ConnectionTask<Socket>>.error(error);
      }
      return Socket.startConnect(InternetAddress.loopbackIPv4, server.port);
    };
    _clients.add(client);
    return client;
  }

  void closeClients() {
    for (final client in _clients) {
      client.close(force: true);
    }
  }

  Future<void> handle(HttpRequest request) async {
    final path = request.uri.path;
    final body = <int>[];
    await for (final chunk in request) {
      body.addAll(chunk);
    }
    final response = request.response;
    if (request.method == 'GET' && path == _metadata) {
      reads++;
      final initial = reads == 1 && firstRead != null;
      final data = reads == 3 && thirdReadOverride != null
          ? thirdReadOverride
          : initial ? firstRead : metadata;
      if (interrupted) {
        // Even a parseable prefix cannot make a short HTTP body complete.
        final socket = await response.detachSocket(writeHeaders: false);
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: 100\r\n'
            'Connection: close\r\n\r\n{"records":[]}');
        await socket.flush();
        await socket.close();
        return;
      }
      response.statusCode = initial ? 200 : status ?? (data == null ? 404 : 200);
      if (response.statusCode == 200) {
        response.headers.contentType = ContentType.json;
        response.add(utf8.encode(data!));
      }
    } else if (request.method == 'OPTIONS') {
      response.statusCode = 200;
    } else {
      effects.add('${request.method} $path');
      switch (request.method) {
        case 'MKCOL':
          response.statusCode = 201;
        case 'GET':
          final original = originals[path];
          if (original == null) {
            response.statusCode = 404;
          } else {
            response.add(original);
          }
        case 'PUT':
          if (path == _metadata) {
            metadata = utf8.decode(body);
          } else {
            originals[path] = body;
          }
          response.statusCode = 201;
        case 'DELETE':
          if (path == _metadata) {
            metadata = null;
          } else {
            originals.remove(path);
          }
          response.statusCode = 204;
        default:
          response.statusCode = 405;
      }
    }
    await response.close();
  }
}
