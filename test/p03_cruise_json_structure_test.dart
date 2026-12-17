import 'dart:convert';
import 'dart:io';

import 'package:cruiseplanner/data/cruise_repository.dart';
import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/documents/document_full_sync_execution_result.dart';
import 'package:cruiseplanner/models/excursion.dart';
import 'package:cruiseplanner/settings/webdav_settings.dart';
import 'package:cruiseplanner/settings/webdav_settings_store.dart';
import 'package:cruiseplanner/store/cruise_store.dart';
import 'package:cruiseplanner/sync/app_sync_progress.dart';
import 'package:cruiseplanner/sync/app_sync_service.dart';
import 'package:cruiseplanner/sync/cruise_persistence_migration.dart';
import 'package:cruiseplanner/sync/cruise_sync_service.dart';
import 'package:cruiseplanner/sync/webdav_sync.dart' show WebDavSync;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cruise_location_migration_test.dart' show legacyLocationPayload;

typedef _Json = Map<String, dynamic>;

const _local = 'cruises_json_v3';
const _legacy = 'cruises_json_v1';
const _baseline = 'cruises_sync_baseline_v3';
const _oldBaseline = 'cruises_sync_baseline_v1';
const _path = '/sync/cruises.json';
const _props = '$_path/';
const _reads = ['PROPFIND $_props', 'GET $_path', 'PROPFIND $_props'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(AppSyncService.resetDebugState);
  tearDown(AppSyncService.resetDebugState);

  // Some shapes already fail at a model cast. Count those as rejection
  // controls, independently of whether a future validator fails earlier.
  final shapeError = anyOf(isA<FormatException>(), isA<TypeError>());
  group('shared decoder', () {
    for (final sample in <String, Object?>{
      'null root': null,
      'scalar root': 42,
      'string root': '[]',
      'single cruise outside the legacy repository': _row(),
      'missing cruises': {'schemaVersion': 4},
      'null cruises': {'schemaVersion': 4, 'cruises': null},
      'object instead of cruises': {'schemaVersion': 4, 'cruises': {}},
      'invalid second cruise': _wrapper([_row(), false]),
      'invalid second legacy cruise': [_row(), null],
    }.entries) {
      test('rejects ${sample.key}', () {
        expect(() => decodeCruisePersistenceData(sample.value), throwsA(shapeError));
      });
    }

    for (final version in [null, 0, -1, '4', 4.0, true]) {
      test('rejects explicit schemaVersion ${jsonEncode(version)}', () {
        final input = _wrapper([])..['schemaVersion'] = version;
        expect(() => decodeCruisePersistenceData(input), throwsFormatException);
      });
    }
    test('reports an unsupported version before reading its collection', () {
      expect(
        () => decodeCruisePersistenceData({'schemaVersion': 5}),
        throwsA(isA<RemoteCruiseSchemaTooNewException>()
            .having((e) => e.remoteSchemaVersion, 'remote', 5)
            .having((e) => e.supportedSchemaVersion, 'supported', 4)),
      );
    });

    for (final field in ['route', 'travel']) {
      test('rejects an unknown $field entry after a valid one', () {
        final row = _row();
        row[field] = [...(row[field] as List), {'type': 'unknown', 'id': 'bad'}];
        final input = _wrapper([row]);
        expect(
          () => decodeCruisePersistenceData(input),
          throwsA(anyOf(isA<ArgumentError>(), isA<FormatException>())),
        );
      });
    }

    // V4 writers emit these lists even when empty. Remove the port when
    // testing locations so a dangling reference cannot mask the defect.
    void collection(String name, String key, _Json Function(_Json) parent) {
      for (final fault in ['missing', 'null', 'object', 'invalid entry']) {
        test('rejects V4 $name.$key with $fault', () {
          final row = _row(withPort: key != 'locations');
          final owner = parent(row);
          final valid = owner[key] as List;
          switch (fault) {
            case 'missing':
              owner.remove(key);
            case 'null':
              owner[key] = null;
            case 'object':
              owner[key] = {'unexpected': valid};
            case 'invalid entry':
              owner[key] = [...valid, 42];
          }
          final input = _wrapper([row]);
          final before = jsonEncode(input);
          final alreadyRejected = key != 'documentIds' &&
              (fault == 'object' || fault == 'invalid entry');
          expect(
            () => decodeCruisePersistenceData(input),
            alreadyRejected ? throwsA(shapeError) : throwsFormatException,
          );
          expect(jsonEncode(input), before);
        });
      }
    }

    for (final key in ['excursions', 'travel', 'route', 'locations', 'documentIds']) {
      collection('cruise', key, (row) => row);
    }
    collection('excursion', 'stops', (row) => row['excursions'][0]);
    collection('excursion', 'documentIds', (row) => row['excursions'][0]);
    collection('hotel', 'documentIds', (row) => row['travel'][0]);
    collection('sea day', 'documentIds', (row) => row['route'][0]);
    collection('port call', 'documentIds', (row) => row['route'][1]);
    _Json plan(_Json row) => row['excursions'][0]['paymentPlan'];
    collection('payment plan', 'parts', plan);
    collection('payment part', 'paymentMethods', (row) => plan(row)['parts'][0]);

    test('rejects blank entries between valid document IDs', () {
      final row = _row()..['documentIds'] = ['first', '  ', 'last'];
      expect(() => decodeCruisePersistenceData(_wrapper([row])), throwsFormatException);
    });
    test('rejects an explicit null list before V3 location migration', () {
      final input = legacyLocationPayload();
      input['cruises'][0]['locations'] = null;
      final before = jsonEncode(input);
      expect(() => decodeCruisePersistenceData(input), throwsFormatException);
      expect(jsonEncode(input), before);
    });
  });

  group('compatibility', () {
    test('V4 retains populated collections, tombstones and intentional empties', () {
      final full = Cruise.fromMap(_row());
      final empty = _emptyCruise();
      final input = cruiseStoragePayload([full, empty]);
      final decoded = decodeCruisePersistenceData(input);
      expect(decoded.wasMigrated, isFalse);
      expect(decoded.cruises, [full, empty]);
      expect(cruiseStoragePayload(decoded.cruises), input);
      expect(decoded.cruises.first.excursions.first.paymentPlan!.paidAmount, 10);
      expect(decoded.cruises.first.excursions.last.deletedAtUtc, isNotNull);
    });
    test('accepts explicit empty nested lists and empty root collections', () {
      final row = _row();
      final tour = row['excursions'][0];
      tour['stops'] = [];
      tour['paymentPlan']['parts'][0]['paymentMethods'] = [];
      final first = decodeCruisePersistenceData(_wrapper([row])).cruises.single;
      expect(first.excursions.first.stops, isEmpty);
      expect(first.excursions.first.paymentPlan!.parts.single.paymentMethods, isEmpty);
      tour['paymentPlan']['parts'] = [];
      final next = decodeCruisePersistenceData(_wrapper([row])).cruises.single;
      expect(next.excursions.first.paymentPlan!.parts, isEmpty);
      for (final input in [[], {'cruises': []}, _wrapper([])]) {
        expect(decodeCruisePersistenceData(input).cruises, isEmpty);
      }
    });

    final rows = legacyLocationPayload()['cruises'];
    for (final sample in <String, Object>{
      'bare list': rows,
      'unversioned wrapper': {'cruises': rows},
      for (final v in [1, 2, 3]) 'V$v': {'schemaVersion': v, 'cruises': rows},
    }.entries) {
      test('${sample.key} migrates omitted historical fields on a copy', () {
        final before = jsonEncode(sample.value);
        final data = decodeCruisePersistenceData(sample.value);
        expect(data.wasMigrated, isTrue);
        final cruise = data.cruises.single;
        expect(cruise.travel, isEmpty);
        expect(cruise.documentIds, isEmpty);
        expect(cruise.excursions.first.stops, isEmpty);
        expect(cruise.route, hasLength(3));
        expect(cruise.locations, hasLength(2));
        expect(cruise.locationName(cruise.excursions.first.locationId), 'Porto');
        expect(cruise.updatedAtUtc, sample.key == 'V3' ? null : DateTime.utc(1970));
        expect(jsonEncode(sample.value), before);
        final saved = cruiseStoragePayload(data.cruises);
        expect(decodeCruisePersistenceData(saved).cruises, data.cruises);
      });
    }
    for (final keyed in [false, true]) {
      test('legacy repository accepts ${keyed ? "ID map" : "single cruise"}', () async {
        final row = rows.single;
        final input = keyed ? {'cruise-1': row} : row;
        SharedPreferences.setMockInitialValues({_legacy: jsonEncode(input)});
        final cruises = await CruiseRepository().load();
        expect(cruises.single.id, 'cruise-1');
        expect(cruises.single.route, hasLength(3));
        expect(await _changedKeys({_legacy: _encode(cruises)}), isEmpty);
      });
    }
  });

  final original = Cruise.fromMap(_row());
  final valid = _encode([original]);
  final damaged = legacyLocationPayload();
  damaged['cruises'][0]['route'][0]['documentIds'] = ['first', false, 'last'];
  final missing = _row()..remove('excursions');
  final wrong = _row()..['documentIds'] = 'doc';
  final badVersion = _wrapper([_row()])..['schemaVersion'] = null;
  final duplicateVisit = legacyLocationPayload();
  duplicateVisit['cruises'][0]['route'][1]['id'] = 'visit-1';

  group('local load and mutation', () {
    for (final sample in <String, Map<String, String>>{
      'duplicate V3 visit ID': {_local: jsonEncode(duplicateVisit)},
      'missing V4 excursions': {_local: jsonEncode(_wrapper([missing]))},
      'explicit null version': {_local: jsonEncode(badVersion)},
      'mixed V3 document IDs': {_local: jsonEncode(damaged)},
      'mixed fallback document IDs': {_legacy: jsonEncode(damaged['cruises'])},
      'invalid cruises type': {_local: '{"schemaVersion":4,"cruises":false}'},
    }.entries) {
      test('${sample.key} cannot publish, migrate or authorize an insert', () async {
        final before = {_baseline: valid, ...sample.value};
        SharedPreferences.setMockInitialValues({...before});
        final store = CruiseStore(
          appSyncService: AppSyncService(settingsStore: _Settings(null)),
        );
        addTearDown(store.dispose);
        var notifications = 0;
        store.addListener(() => notifications++);
        var rejected = false;
        try {
          await store.load();
        } on FormatException {
          rejected = true;
        }
        final afterRead = await _changedKeys(before);
        var blocked = false;
        try {
          await store.upsertCruise(_emptyCruise());
        } on StateError {
          blocked = true;
        }
        expect({
          'load rejected': rejected,
          'changes on read': afterRead,
          'insert blocked': blocked,
          'changes after insert': await _changedKeys(before),
          'loaded': store.isLoaded,
          'notifications': notifications,
          'stored': store.cruises,
          'visible': store.activeCruises,
          'insert': store.getById<Cruise>('empty'),
        }, {
          'load rejected': true,
          'changes on read': [],
          'insert blocked': true,
          'changes after insert': [],
          'loaded': false,
          'notifications': 0,
          'stored': [],
          'visible': [],
          'insert': null,
        });
      });
    }
  });

  test('a cross-cruise upsert cannot replace a hidden index entry', () async {
    final before = {_local: valid};
    SharedPreferences.setMockInitialValues({...before});
    final store = CruiseStore(
      appSyncService: AppSyncService(settingsStore: _Settings(null)),
    );
    addTearDown(store.dispose);
    await store.load();
    var notifications = 0;
    store.addListener(() => notifications++);
    final other = _emptyCruise().copyWith(excursions: [
      original.excursions.first.copyWith(id: 'hidden'),
    ]);
    var rejected = false;
    try {
      await store.upsertCruise(other);
    } on FormatException {
      rejected = true;
    }
    expect({
      'rejected': rejected,
      'changed keys': await _changedKeys(before),
      'notifications': notifications,
      'snapshot': store.cruises,
      'hidden': store.getById<Excursion>('hidden'),
      'original': store.getById<Excursion>('tour'),
    }, {
      'rejected': true,
      'changed keys': [],
      'notifications': 0,
      'snapshot': [original],
      'hidden': null,
      'original': original.excursions.first,
    });
  });

  test('a non-serializable price cannot replace the last valid snapshot', () async {
    final before = {_local: valid};
    SharedPreferences.setMockInitialValues({...before});
    final store = CruiseStore(
      appSyncService: AppSyncService(settingsStore: _Settings(null)),
    );
    addTearDown(store.dispose);
    await store.load();
    final tour = original.excursions.first;
    final candidate = original.copyWith(excursions: [
      tour.copyWith(price: double.infinity),
      original.excursions.last,
    ]);
    await expectLater(store.replaceAll([candidate]), throwsFormatException);
    expect(store.cruises, [original]);
    expect(store.getById<Excursion>(tour.id), tour);
    expect(await _changedKeys(before), isEmpty);
  });

  final invalidDeletion = cruiseCodecPayload();
  invalidDeletion['cruises'][0]['excursions'][1]['deletedAtUtc'] = 'invalid';
  final unknownMode = cruiseCodecPayload();
  unknownMode['cruises'][0]['excursions'][0]['paymentPlan']['mode'] = 'other';
  final duplicateTour = cruiseCodecPayload();
  duplicateTour['cruises'][0]['excursions'][1]['id'] = 'tour';
  for (final (source, name, input) in [
    (_Source.local, 'unreadable deletion', invalidDeletion),
    (_Source.baseline, 'unknown payment mode', unknownMode),
    (_Source.remote, 'tour ID reused by a tombstone', duplicateTour),
  ]) {
    test('sync rejects ${source.name} $name', () => _rejectSync(
      source, jsonEncode(input), original, isA<FormatException>(),
    ));
  }

  for (final source in _Source.values) {
    group('sync rejects ${source.name}', () {
      final format = isA<FormatException>();
      for (final (name, input, error) in <(String, Object?, Matcher)>[
        ('null schema', badVersion, format),
        ('missing V4 excursions', _wrapper([missing]), format),
        ('non-list document IDs', _wrapper([wrong]), format),
        ('mixed V3 document IDs', damaged, format),
        ('null root', null, shapeError),
        ('invalid second cruise', _wrapper([_row(), false]), shapeError),
        ('invalid cruises type', {'schemaVersion': 4, 'cruises': false}, format),
        (
          'future schema',
          {'schemaVersion': 5, 'cruises': []},
          isA<RemoteCruiseSchemaTooNewException>(),
        ),
      ]) {
        test(name, () => _rejectSync(source, jsonEncode(input), original, error));
      }
    });
  }
  _syncControls();
}

_Json _wrapper(List<Object?> rows) => {'schemaVersion': 4, 'cruises': rows};

// Shared mutable V4 fixture for the codec and sync boundary tests.
Map<String, dynamic> cruiseCodecPayload() => _wrapper([_row()]);

String _encode(List<Cruise> cruises) => jsonEncode(cruiseStoragePayload(cruises));

_Json _row({bool withPort = true}) => {
  'id': 'shared',
  'title': 'Synthetic cruise',
  'ship': {'name': 'Test ship'},
  'period': {'start': '2026-03-01', 'end': '2026-03-08'},
  'documentIds': ['doc'],
  'locations': [
    {'id': 'place', 'name': 'Test port', 'type': 'port'},
  ],
  'route': [
    <String, dynamic>{
      'type': 'sea', 'id': 'sea', 'date': '2026-03-02', 'documentIds': ['sea-doc'],
    },
    if (withPort)
      <String, dynamic>{
        'type': 'port', 'id': 'visit', 'date': '2026-03-03',
        'locationId': 'place', 'documentIds': ['port-doc'],
      },
  ],
  'travel': [
    <String, dynamic>{
      'type': 'hotel', 'id': 'stay', 'name': 'Test hotel',
      'start': '2026-02-28', 'documentIds': ['hotel-doc'],
    },
  ],
  'excursions': [
    <String, dynamic>{
      'id': 'tour', 'title': 'Walk', 'date': '2026-03-03',
      'documentIds': ['tour-doc'],
      'stops': [
        {'id': 'stop', 'name': 'Park'},
      ],
      'price': 10, 'currency': 'EUR',
      'paymentPlan': <String, dynamic>{
        'mode': 'fullOnBooking',
        'parts': [
          <String, dynamic>{
            'amount': 10, 'trigger': 'onBooking', 'isPaid': true,
            'paymentMethods': ['creditCard'],
          },
        ],
      },
    },
    {
      'id': 'hidden', 'title': 'Deleted', 'date': '2026-03-04',
      'stops': [], 'documentIds': [], 'deletedAtUtc': '2026-01-01T00:00:00Z',
    },
  ],
};

Cruise _emptyCruise() => Cruise.fromMap(_row()).copyWith(
  id: 'empty', excursions: [], travel: [], route: [], locations: [], documentIds: [],
);

Future<List<String>> _changedKeys(Map<String, String> before) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return [
    for (final key in {...before.keys, ...prefs.getKeys()})
      if (before[key] != prefs.get(key)) key,
  ];
}

enum _Source { local, baseline, remote }

Future<void> _rejectSync(
  _Source source,
  String invalid,
  Cruise original,
  Matcher expectedError,
) async {
  final localFailure = source == _Source.local;
  final remoteFailure = source == _Source.remote;
  // Keep the other two copies identical for one-sided damage. A bad
  // baseline must also block a legitimate pending local edit.
  final local = source == _Source.baseline
      ? original.copyWith(title: 'Pending local edit')
      : original;
  final valid = _encode([original]);
  final remote = ' ${remoteFailure ? invalid : valid}\n';
  final initial = {
    _local: ' ${_encode([local])}\n',
    _baseline: source == _Source.baseline ? invalid : ' $valid\n',
    _legacy: '[]',
    _oldBaseline: '[]',
  };
  SharedPreferences.setMockInitialValues({...initial});
  final dav = await _Dav.start(remote);
  final store = dav.store();
  await store.load();
  expect(store.cruises, [local]);
  final visible = local.copyWith(excursions: [local.excursions.first]);
  final before = {...initial};
  if (localFailure) {
    // The sync refresh must revoke write access and keep the last projection.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_local, invalid);
    before[_local] = invalid;
  }
  final terminal = <AppSyncProgressStage>[];
  store.addListener(() {
    final progress = store.appSyncProgress;
    if (progress != null && progress.isTerminal) terminal.add(progress.stage);
  });

  AppSyncResult? result;
  Object? thrown;
  try {
    result = await HttpOverrides.runWithHttpOverrides(store.runAppSync, dav);
  } catch (error) {
    if (!localFailure) rethrow;
    expect(error, expectedError);
    thrown = error;
  }
  final records = store.cruises;
  final active = store.activeCruises;
  expect({
    'local rejection': thrown != null,
    'outcome': result?.outcome,
    'failed stage': store.appSyncProgress?.failedStage,
    'terminal': terminal,
    'merge acknowledged': result?.mergedCruises != null,
    'documents started': dav.documentRuns,
    'documents acknowledged': result?.documentSyncResult != null,
    'requests': remoteFailure ? dav.transfers : dav.history,
    'backups': dav.backups,
    'remote intact': dav.body == remote,
    'changed keys': await _changedKeys(before),
    'loaded': store.isLoaded,
    'full snapshot intact': records.length == 1 && records.first == local,
    'visible snapshot intact': active.length == 1 && active.first == visible,
    'indexed tour intact': store.getById<Excursion>('tour') == local.excursions.first,
    'hidden tour': store.getById<Excursion>('hidden'),
  }, {
    'local rejection': localFailure,
    'outcome': localFailure ? null : AppSyncOutcome.failed,
    'failed stage': localFailure ? null : AppSyncProgressStage.cruiseDataSync,
    'terminal': [AppSyncProgressStage.failed],
    'merge acknowledged': false,
    'documents started': 0,
    'documents acknowledged': false,
    'requests': remoteFailure ? _reads : [],
    'backups': [],
    'remote intact': true,
    'changed keys': [],
    'loaded': !localFailure,
    'full snapshot intact': true,
    'visible snapshot intact': true,
    'indexed tour intact': true,
    'hidden tour': null,
  });
  if (!localFailure) expect(dav.cruiseFailure, expectedError);
  if (localFailure) {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_local, initial[_local]!);
    await store.load();
    expect(store.isLoaded, isTrue);
    expect(store.cruises, [local]);
    expect(await _changedKeys(initial), isEmpty);
  }
}

void _syncControls() {
  test('a rejected reread revokes the earlier WebDAV upload permission', () async {
    final dav = await _Dav.start(_encode([_emptyCruise()]));
    final webDav = WebDavSync(dav.settings);
    await HttpOverrides.runWithHttpOverrides(() async {
      final valid = await webDav.downloadCruises();
      expect(webDav.currentETag, '"initial"');
      final invalid = jsonEncode(_wrapper([_row()..remove('travel')]));
      dav.body = invalid;
      var rejected = false;
      try {
        await webDav.downloadCruises();
      } on FormatException {
        rejected = true;
      }
      final etag = webDav.currentETag;
      var blocked = false;
      try {
        await webDav.uploadCruises(valid);
      } on StateError {
        blocked = true;
      }
      expect({
        'rejected': rejected,
        'etag': etag,
        'blocked': blocked,
        'requests': dav.transfers,
        'remote intact': dav.body == invalid,
      }, {
        'rejected': true,
        'etag': null,
        'blocked': true,
        'requests': [..._reads, ..._reads],
        'remote intact': true,
      });
    }, dav);
  });

  test('an intentionally empty remote list permits a complete sync', () async {
    final local = [_emptyCruise()];
    final saved = _encode(local);
    final initial = {_local: saved, _baseline: _encode([])};
    SharedPreferences.setMockInitialValues({...initial});
    const remote = ' {"cruises":[]}\n';
    final dav = await _Dav.start(remote);
    final store = dav.store();
    final result = await HttpOverrides.runWithHttpOverrides(store.runAppSync, dav);
    expect(result.outcome, AppSyncOutcome.succeeded, reason: result.failureMessage);
    expect(result.mergedCruises, local);
    expect(store.appSyncProgress?.stage, AppSyncProgressStage.completed);
    expect(dav.documentRuns, 1);
    expect(dav.backups, [remote]);
    expect(dav.body, saved);
    expect(await _changedKeys({_local: saved, _baseline: saved}), isEmpty);
  });

  for (final key in [_baseline, _oldBaseline]) {
    test('bare list in $key uses the historical schema for that key', () async {
      final base = _emptyCruise();
      final local = base.copyWith(updatedAtUtc: DateTime.utc(1970));
      final remote = base.copyWith(title: 'Remote edit');
      // V1 fills the missing time with the epoch, so only remote changed.
      // V3 keeps null, so both changed and the dated local revision wins.
      final expected = key == _oldBaseline ? remote : local;
      final before = {key: jsonEncode([base.toMap()])};
      SharedPreferences.setMockInitialValues({...before});
      final dav = await _Dav.start(_encode([remote]));
      final service = CruiseSyncService(WebDavSync(dav.settings));
      final merged = await HttpOverrides.runWithHttpOverrides(
        () => service.sync([local]), dav,
      );
      expect(merged, [expected]);
      final saved = _encode([expected]);
      expect(dav.body, saved);
      expect(await _changedKeys({...before, _baseline: saved}), isEmpty);
    });
  }
}

class _Settings extends WebDavSettingsStore {
  _Settings(this.value);
  final WebDavSettings? value;

  @override
  Future<WebDavSettings?> load() async => value;
}

// Use the production cruise transport. Keep all connections on loopback and
// record attempted mutations even when their preconditions fail.
class _Dav extends HttpOverrides {
  _Dav(this.server, this.body);

  final HttpServer server;
  String body;
  final history = <String>[];
  final backups = <String>[];
  final _clients = <HttpClient>[];
  int documentRuns = 0;
  Object? cruiseFailure;

  // OPTIONS may precede the reads. Keep every MKCOL, COPY and PUT visible.
  List<String> get transfers =>
      history.where((op) => !op.startsWith('OPTIONS ')).toList();

  static Future<_Dav> start(String body) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dav = _Dav(server, body);
    final requests = server.listen(dav.handle);
    addTearDown(() async {
      for (final client in dav._clients) {
        client.close(force: true);
      }
      await server.close(force: true);
      await requests.cancel();
    });
    return dav;
  }

  WebDavSettings get settings => WebDavSettings(
    baseUrl: 'http://127.0.0.1:${server.port}',
    username: 'synthetic',
    password: 'unused',
    remotePath: _path,
  );

  CruiseStore store() {
    final store = CruiseStore(
      appSyncService: AppSyncService(
        settingsStore: _Settings(settings),
        cruiseSyncRunner: (webDav, local) async {
          try {
            return await CruiseSyncService(webDav).sync(local);
          } catch (error) {
            // AppSyncService translates the exception to a failed result.
            cruiseFailure = error;
            rethrow;
          }
        },
        documentSyncRunner: (_, _) async {
          documentRuns++;
          return const DocumentFullSyncExecutionResult(
            analysis: null,
            analysisErrorMessage: null,
            executedPhases: [],
            phase3Result: null,
            phase4Result: null,
            phase5Result: null,
            phase6Result: null,
          );
        },
      ),
    );
    addTearDown(store.dispose);
    return store;
  }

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
        throw StateError('Only the local WebDAV fixture is allowed.');
      }
      return Socket.startConnect(InternetAddress.loopbackIPv4, server.port);
    };
    _clients.add(client);
    return client;
  }

  Future<void> handle(HttpRequest request) async {
    final path = request.uri.path;
    history.add('${request.method} $path');
    final data = await utf8.decoder.bind(request).join();
    final response = request.response;
    final matches = request.headers.value('if-match') == '"initial"';
    switch ((request.method, path)) {
      case ('OPTIONS', _):
        response.statusCode = 200;
      case ('MKCOL', _):
        response.statusCode = 201;
      case ('PROPFIND', _props):
        response.statusCode = 207;
        response.headers.contentType = ContentType(
          'application', 'xml', charset: 'utf-8',
        );
        response.write('''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:"><d:response>
<d:href>$_path</d:href><d:propstat><d:prop>
<d:resourcetype/><d:getcontentlength>${utf8.encode(body).length}</d:getcontentlength>
<d:getetag>"initial"</d:getetag></d:prop>
<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>''');
      case ('GET', _path):
        response.headers.contentType = ContentType.json;
        response.write(body);
      case ('COPY', _path):
        if (matches) backups.add(body);
        response.statusCode = matches ? 201 : 412;
      case ('PUT', _path):
        if (matches) {
          body = data;
          response.headers.set('etag', '"updated"');
        }
        response.statusCode = matches ? 204 : 412;
      default:
        response.statusCode = 405;
    }
    await response.close();
  }
}
