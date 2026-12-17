import 'dart:convert';
import 'dart:io';

import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/documents/document_kind.dart';
import 'package:cruiseplanner/models/documents/document_record.dart';
import 'package:cruiseplanner/settings/webdav_settings.dart';
import 'package:cruiseplanner/settings/webdav_settings_store.dart';
import 'package:cruiseplanner/store/cruise_store.dart';
import 'package:cruiseplanner/sync/app_sync_progress.dart';
import 'package:cruiseplanner/sync/app_sync_service.dart';
import 'package:cruiseplanner/sync/cruise_persistence_migration.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _current = 'cruises_json_v3';
const _legacy = 'cruises_json_v1';
const _baseline = 'cruises_sync_baseline_v3';
const _oldBaseline = 'cruises_sync_baseline_v1';
const _documents = 'document_store_v1';
const _cruisePath = '/sync/cruises.json';
// readProps appends a slash to the PROPFIND target only.
const _cruisePropsPath = '$_cruisePath/';
const _metadataPath = '/sync/documents/metadata/documents.json';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(AppSyncService.resetDebugState);
  tearDown(AppSyncService.resetDebugState);

  final original = _cruise('shared');
  final stale = jsonEncode([_row('shared')..['title'] = 'Stale title']);
  final valid = _payload([original]);
  final incoming = _cruise('insert');

  Map<String, Map<String, Object>> invalid(String primary, String legacy) => {
    'empty current': {primary: ''},
    'whitespace current': {primary: ' \t\r\n '},
    'blank current with stale legacy': {primary: ' ', legacy: stale},
    'malformed current with stale legacy': {primary: '{', legacy: stale},
    'non-string current with stale legacy': {primary: 42, legacy: stale},
    'absent current and empty legacy': {legacy: ''},
    'absent current and whitespace legacy': {legacy: '\n\t '},
    'absent current and malformed legacy': {legacy: '{"cruises":'},
    'absent current and non-string legacy': {legacy: false},
  };

  for (final sample in invalid(_current, _legacy).entries) {
    final before = {...sample.value, _baseline: valid};
    final name = sample.key;

    test('load rejects $name without publishing or migrating', () async {
      final store = _localStore(before);
      var notifications = 0;
      store.addListener(() => notifications++);
      final rejected = await _rejected(store.load, before);
      expect({
        'rejected': rejected,
        'loaded': store.isLoaded,
        'notifications': notifications,
        'records': store.cruises,
        'visible': store.activeCruises,
        'changed keys': await _changedKeys(before),
      }, {
        'rejected': true,
        'loaded': false,
        'notifications': 0,
        'records': [],
        'visible': [],
        'changed keys': [],
      });
    });

    test('upsert cannot overwrite $name after load', () async {
      final store = _localStore(before);
      // Exercise the write even when the reader already rejects the input.
      final readRejected = await _rejected(store.load, before);
      final writeRejected = await _rejected(
        () => store.upsertCruise(incoming),
        before,
      );
      expect({
        'read rejected': readRejected,
        'write rejected': writeRejected,
        'changed keys': await _changedKeys(before),
        'records': store.cruises,
        'visible': store.activeCruises,
        'indexed insert': store.getById<Cruise>(incoming.id),
      }, {
        'read rejected': true,
        'write rejected': true,
        'changed keys': [],
        'records': [],
        'visible': [],
        'indexed insert': null,
      });
    });

    _syncTest(
      'full sync rejects local $name with unchanged remote',
      preferences: before,
      remote: [original],
    );
  }

  final edited = original.copyWith(
    title: 'Local edit',
    updatedAtUtc: DateTime.utc(2026, 2),
  );
  _syncTest(
    'full sync rejects a blank reread and keeps the last loaded cruise',
    preferences: {_baseline: valid},
    local: [edited],
    remote: [original],
    corruptAfterLoad: true,
  );

  for (final sample in invalid(_baseline, _oldBaseline).entries) {
    _syncTest(
      'full sync rejects baseline ${sample.key} before uploading edits',
      preferences: sample.value,
      local: [edited],
      remote: [original],
    );
  }

  group('valid local preferences', () {
    for (final sample in <String, Map<String, Object>>{
      'first installation': {},
      'explicit empty collection before stale legacy': {
        _current: _payload([]),
        _legacy: stale,
      },
    }.entries) {
      test('${sample.key} allows the first insert', () async {
        final store = _localStore(sample.value);
        await store.load();
        expect(store.isLoaded, isTrue);
        expect(store.cruises, isEmpty);
        expect(await _changedKeys(sample.value), isEmpty);
        await store.upsertCruise(incoming);
        final saved = store.cruises.single;
        expect(saved.updatedAtUtc, isNotNull);
        expect(saved, incoming.copyWith(updatedAtUtc: saved.updatedAtUtc));
        expect(store.activeCruises, [saved]);
        final after = {...sample.value, _current: _payload([saved])};
        expect(await _changedKeys(after), isEmpty);
      });
    }

    test('absent current migrates legacy and retains the original', () async {
      final before = {_legacy: jsonEncode([_row('shared')])};
      final store = _localStore(before);
      await store.load();
      expect(store.cruises, [original]);
      expect(store.getCruise(original.id), original);
      expect(original.route.single.id, 'shared-visit');
      expect(original.excursions.single.locationId, original.locations.single.id);
      expect(original.travel.single.id, 'shared-hotel');
      expect(await _changedKeys({...before, _current: valid}), isEmpty);
    });

    test('current wins over stale legacy without a rewrite', () async {
      final before = {_current: ' $valid\n', _legacy: stale};
      final store = _localStore(before);
      await store.load();
      expect(store.cruises, [original]);
      expect(store.activeCruises, [original]);
      expect(await _changedKeys(before), isEmpty);
    });
  });

  group('valid full sync', () {
    for (final sample in <String, Map<String, Object>>{
      'absent baseline': {},
      'explicit empty baseline': {_baseline: _payload([])},
    }.entries) {
      _syncTest(
        '${sample.key} keeps independent inserts',
        preferences: sample.value,
        local: [incoming],
        remote: [original],
        expectedMerge: [incoming, original],
      );
    }

    // At equal timestamps, ignoring the baseline would select the local
    // title. Only the remote title changed relative to the real baseline.
    final remoteEdit = original.copyWith(title: 'Remote edit');
    final rows = [_row('shared'), _row('second')];
    final second = _cruise('second');
    final localEdit = second.copyWith(title: 'Independent local edit');
    for (final sample in <String, Map<String, Object>>{
      'current wrapper before conflicting legacy': {
        _baseline: _payload([original, second]),
        // The wrong baseline would make the local title look changed.
        _oldBaseline: jsonEncode([_row('shared')..['title'] = remoteEdit.title]),
      },
      'historical V3 list': {_baseline: jsonEncode(rows)},
      'historical V3 wrapper': {
        _baseline: jsonEncode({'schemaVersion': 3, 'cruises': rows}),
      },
      'fallback V1 list': {_oldBaseline: jsonEncode(rows)},
      'fallback V1 wrapper': {
        _oldBaseline: jsonEncode({'schemaVersion': 1, 'cruises': rows}),
      },
    }.entries) {
      _syncTest(
        '${sample.key} keeps independent updates',
        preferences: sample.value,
        local: [original, localEdit],
        remote: [remoteEdit, second],
        expectedMerge: [remoteEdit, localEdit],
      );
    }
  });
}

CruiseStore _localStore(Map<String, Object> values) {
  SharedPreferences.setMockInitialValues({...values});
  final store = CruiseStore(
    appSyncService: AppSyncService(settingsStore: _Settings(null)),
  );
  addTearDown(store.dispose);
  return store;
}

// Compare the backing mock, including missing keys, types and exact strings.
// Report key names so that a large JSON diff cannot hide the transfer history.
Future<List<String>> _changedKeys(Map<String, Object> expected) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return [
    for (final key in {...expected.keys, ...prefs.getKeys()})
      if (prefs.get(key) != expected[key]) key,
  ];
}

Future<bool> _rejected(
  Future<void> Function() action,
  Map<String, Object> values,
) async {
  try {
    await action();
    return false;
  } on FormatException {
    return true;
  } on StateError {
    return true;
  } on TypeError {
    // SharedPreferences.getString currently casts non-string values.
    if (values.values.every((value) => value is String)) rethrow;
    return true;
  }
}

void _syncTest(
  String name, {
  required Map<String, Object> preferences,
  required List<Cruise> remote,
  List<Cruise>? local,
  List<Cruise>? expectedMerge,
  bool corruptAfterLoad = false,
}) {
  test(name, () async {
    // One pending metadata change makes an unintended document phase
    // observable without touching original files or platform directories.
    final active = _metadata(deleted: false);
    final deleted = _metadata(deleted: true);
    final before = {
      ...preferences,
      if (local != null) _current: _payload(local),
      _documents: deleted,
    };
    SharedPreferences.setMockInitialValues({...before});
    final original = ' ${_payload(remote)}\n';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dav = _Dav(server, original, active);
    final requests = server.listen(dav.handle);
    addTearDown(() async {
      dav.closeClients();
      await server.close(force: true);
      await requests.cancel();
    });
    final store = CruiseStore(
      appSyncService: AppSyncService(settingsStore: _Settings(dav.settings)),
    );
    addTearDown(store.dispose);
    if (corruptAfterLoad) {
      await store.load();
      expect(store.cruises, local);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_current, ' \t');
      before[_current] = ' \t';
    }
    final terminal = <AppSyncProgressStage>[];
    store.addListener(() {
      final progress = store.appSyncProgress;
      if (progress != null && progress.isTerminal) terminal.add(progress.stage);
    });

    Future<AppSyncResult> sync() =>
        HttpOverrides.runWithHttpOverrides(store.runAppSync, dav);

    if (expectedMerge == null) {
      AppSyncResult? result;
      final threw = await _rejected(() async {
        result = await sync();
      }, before);
      // Local read errors escape the store. A baseline error reaches the
      // app service's failure result during the cruise stage.
      final localReadError = local == null || corruptAfterLoad;
      expect({
        'outcome': result?.outcome,
        'threw': threw,
        'failed stage': store.appSyncProgress?.failedStage,
        'merged': result?.mergedCruises,
        'document result': result?.documentSyncResult != null,
        'terminal progress': terminal,
        'requests': dav.history,
        'backups': dav.backups,
        'remote cruises preserved': dav.cruises == original,
        'remote metadata preserved': dav.metadata == active,
        'changed keys': await _changedKeys(before),
        if (!corruptAfterLoad) 'loaded': store.isLoaded,
        'records': store.cruises,
        'visible': store.activeCruises,
        'indexed': store.getById<Cruise>(remote.single.id),
      }, {
        'outcome': localReadError ? null : AppSyncOutcome.failed,
        'threw': localReadError,
        'failed stage': localReadError ? null : AppSyncProgressStage.cruiseDataSync,
        'merged': null,
        'document result': false,
        'terminal progress': local == null ? [] : [AppSyncProgressStage.failed],
        'requests': [],
        'backups': [],
        'remote cruises preserved': true,
        'remote metadata preserved': true,
        'changed keys': [],
        if (!corruptAfterLoad) 'loaded': local != null,
        'records': local ?? [],
        'visible': local ?? [],
        'indexed': local?.single,
      });
      return;
    }

    final result = await sync();
    expect(result.outcome, AppSyncOutcome.succeeded, reason: result.failureMessage);
    expect(result.localCruisesAtSyncStart, local);
    expect(result.mergedCruises, expectedMerge);
    expect(
      result.documentSyncResult!.completedRemoteSoftDeleteDocumentIds,
      ['doc'],
    );
    expect(terminal, [AppSyncProgressStage.completed]);
    expect(store.cruises, expectedMerge);
    expect(store.activeCruises, expectedMerge);
    expect(dav.backups, [original]);
    final transfers = dav.history.where(
      (op) => !op.startsWith('OPTIONS ') && !op.startsWith('MKCOL '),
    );
    expect(transfers, [
      'PROPFIND $_cruisePropsPath',
      'GET $_cruisePath',
      'PROPFIND $_cruisePropsPath',
      'COPY $_cruisePath',
      'PUT $_cruisePath',
      'GET $_metadataPath',
      'GET $_metadataPath',
      'PUT $_metadataPath',
    ]);
    final saved = _payload(expectedMerge);
    expect(dav.cruises, saved);
    expect(dav.metadata, deleted);
    final after = {...before, _current: saved, _baseline: saved};
    expect(await _changedKeys(after), isEmpty);
  });
}

Map<String, dynamic> _row(String id) => {
  'id': id,
  'title': 'Cruise $id',
  'ship': {'name': 'Test ship'},
  'period': {'start': '2026-03-01', 'end': '2026-03-08'},
  'updatedAtUtc': '2026-01-01T00:00:00Z',
  'route': [
    {
      'id': '$id-visit',
      'type': 'port',
      'portName': 'Test port',
      'date': '2026-03-02',
      'updatedAtUtc': '2026-01-01T00:00:00Z',
    },
  ],
  'excursions': [
    {
      'id': '$id-tour',
      'title': 'Walk',
      'port': 'Test port',
      'date': '2026-03-02',
      'updatedAtUtc': '2026-01-01T00:00:00Z',
    },
  ],
  'travel': [
    {
      'id': '$id-hotel',
      'type': 'hotel',
      'name': 'Test hotel',
      'start': '2026-02-28',
      'updatedAtUtc': '2026-01-01T00:00:00Z',
    },
  ],
};

Cruise _cruise(String id) =>
    decodeCruisePersistenceData([_row(id)]).cruises.single;

String _payload(List<Cruise> cruises) =>
    jsonEncode(cruiseStoragePayload(cruises));

String _metadata({required bool deleted}) {
  final bytes = utf8.encode('Synthetic document');
  final record = DocumentRecord(
    id: 'doc',
    kind: DocumentKind.unknown,
    title: 'Synthetic document',
    originalFileName: 'doc.txt',
    mimeType: 'text/plain',
    fileExtension: 'txt',
    localRelativePath: 'documents/doc/original.txt',
    byteSize: bytes.length,
    contentHash: sha256.convert(bytes).toString(),
    createdAt: DateTime.utc(2025),
    updatedAt: DateTime.utc(2025, deleted ? 3 : 2),
    deleted: deleted,
  );
  return jsonEncode({'records': [record.toJson()]});
}

class _Settings extends WebDavSettingsStore {
  _Settings(this.settings);

  final WebDavSettings? settings;

  @override
  Future<WebDavSettings?> load() async => settings;
}

// Restrict the production HTTP clients to this test's server, including
// redirects. Record attempts before checking conditions or accepting writes.
class _Dav extends HttpOverrides {
  _Dav(this.server, this.cruises, this.metadata);

  final HttpServer server;
  String cruises;
  String metadata;
  final history = <String>[];
  final backups = <String>[];
  final _clients = <HttpClient>[];
  String _etag = '"initial"';

  WebDavSettings get settings => WebDavSettings(
    baseUrl: 'http://127.0.0.1:${server.port}',
    username: 'synthetic',
    password: 'unused',
    remotePath: _cruisePath,
  );

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, host, port) {
      if (uri.scheme != 'http' ||
          uri.host != '127.0.0.1' ||
          uri.port != server.port ||
          host != null ||
          port != null) {
        throw StateError('Only the isolated WebDAV fixture is allowed.');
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
    history.add('${request.method} $path');
    final body = await utf8.decoder.bind(request).join();
    final response = request.response;
    final matches = request.headers.value('if-match') == _etag;
    switch ((request.method, path)) {
      case ('OPTIONS', _):
        response.statusCode = 200;
      case ('MKCOL', _):
        response.statusCode = 201;
      case ('PROPFIND', _cruisePropsPath):
        response.statusCode = 207;
        response.headers.contentType = ContentType(
          'application', 'xml', charset: 'utf-8',
        );
        response.write('''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:"><d:response>
<d:href>$_cruisePath</d:href><d:propstat><d:prop>
<d:resourcetype/><d:getcontentlength>${utf8.encode(cruises).length}</d:getcontentlength>
<d:getetag>$_etag</d:getetag></d:prop>
<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>''');
      case ('GET', _cruisePath):
        response.headers.contentType = ContentType.json;
        response.write(cruises);
      case ('GET', _metadataPath):
        response.headers.contentType = ContentType.json;
        response.write(metadata);
      case ('COPY', _cruisePath):
        if (matches) backups.add(cruises);
        response.statusCode = matches ? 201 : 412;
      case ('PUT', _cruisePath):
        if (matches) {
          cruises = body;
          _etag = '"updated"';
          response.headers.set('etag', _etag);
        }
        response.statusCode = matches ? 204 : 412;
      case ('PUT', _metadataPath):
        metadata = body;
        response.statusCode = 201;
      default:
        response.statusCode = 405;
    }
    await response.close();
  }
}
