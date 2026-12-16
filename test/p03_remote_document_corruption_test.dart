import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cruiseplanner/models/documents/document_full_sync_execution_result.dart';
import 'package:cruiseplanner/models/documents/document_kind.dart';
import 'package:cruiseplanner/models/documents/document_record.dart';
import 'package:cruiseplanner/models/documents/document_sync_execution_result.dart';
import 'package:cruiseplanner/services/documents/document_file_store.dart';
import 'package:cruiseplanner/services/documents/document_remote_store.dart';
import 'package:cruiseplanner/services/documents/document_sync_execution_service.dart';
import 'package:cruiseplanner/settings/webdav_settings.dart';
import 'package:cruiseplanner/store/document_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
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

String _content(String id) => 'Synthetic TB-003 file $id';
String _remotePath(DocumentRecord r) =>
    '/sync/documents/files/${r.id}/original.txt';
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
      for (final record in records) {
        final file = await files.resolveAbsoluteFile(record.localRelativePath);
        await file.writeAsString(_content(record.id));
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
      dav.files[_remotePath(record)] = _content(record.id);
    }
    final fixture = _Fixture(dav, files, original, await files.snapshot());
    await HttpOverrides.runWithHttpOverrides(() => check(fixture), dav);
  });
}

class _Fixture {
  _Fixture(this.dav, this.files, this.localBefore, this.filesBefore)
      : remoteBefore = dav.metadata,
        remoteFilesBefore = Map.of(dav.files);

  final _Dav dav;
  final _Files files;
  final String localBefore;
  final Map<String, String> filesBefore;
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
      'local metadata preserved': prefs.getString(_key) == localBefore,
      'local originals': await files.snapshot(),
      'any completed action': acknowledged,
    }, {
      'operations after metadata GET': [],
      'remote metadata preserved': true,
      'remote originals': remoteFilesBefore,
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
  }
}

class _Files extends DocumentFileStore {
  _Files(this.directory);

  final Directory directory;

  @override
  Future<File> resolveAbsoluteFile(String relativePath) async {
    final record = [_peer, _incoming, _upload].singleWhere(
      (r) => r.localRelativePath == relativePath,
    );
    return File('${directory.path}/${record.id}');
  }

  Future<Map<String, String>> snapshot() async {
    final result = <String, String>{};
    await for (final file in directory.list()) {
      result[file.uri.pathSegments.last] = await File(file.path).readAsString();
    }
    return result;
  }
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
  final files = <String, String>{};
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
    final body = await utf8.decoder.bind(request).join();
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
          final original = files[path];
          if (original == null) {
            response.statusCode = 404;
          } else {
            response.write(original);
          }
        case 'PUT':
          if (path == _metadata) {
            metadata = body;
          } else {
            files[path] = body;
          }
          response.statusCode = 201;
        case 'DELETE':
          if (path == _metadata) {
            metadata = null;
          } else {
            files.remove(path);
          }
          response.statusCode = 204;
        default:
          response.statusCode = 405;
      }
    }
    await response.close();
  }
}
