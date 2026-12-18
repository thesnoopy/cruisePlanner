import 'dart:convert';
import 'dart:io';

import 'package:cruiseplanner/persistence/local_files.dart';
import 'package:cruiseplanner/persistence/local_persistence.dart';
import 'package:cruiseplanner/sync/cruise_persistence_migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

class LockedStorage extends LocalFiles {
  @override
  Future<Map<String, FileSystemEntityType>> children(String directory) async {
    throw const FileSystemException('Locked storage');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('migration restarts at every filesystem mutation without source writes', () async {
    int? count;
    for (var stop = 0; stop <= (count ?? 0); stop++) {
      final fixture = await Fixture.create();
      try {
        await fixture.put('a');
        final values = legacy();
        final before = jsonEncode(values);
        Future<LegacySnapshot> reader() async => LegacySnapshot(values,
            installation: InstallationEvidence.verifiedLegacy);
        final files = InterruptedFiles(stop);
        final work = fixture.open(files).migrate(reader);
        if (stop == 0) {
          await work;
          count = files.events.length;
          expect(files.events, contains('current.json'));
        } else {
          await expectLater(work, throwsA(isA<FileSystemException>()));
        }
        final migrated = await fixture.open().migrate(reader);
        expect(migrated.revision, 1);
        expect(migrated.cruises.single.title, 'Local');
        expect(migrated.records.last.deleted, isTrue);
        expect(await fixture.original('a').readAsBytes(), content);
        expect(jsonEncode(values), before);
        final replay = await fixture.open().migrate(() => fail('Already committed'));
        expect(replay.commitId, migrated.commitId);
      } finally {
        await fixture.dispose();
      }
    }
  });

  late Fixture fixture;
  late LocalPersistence store;
  setUp(() async {
    fixture = await Fixture.create();
    store = fixture.open();
  });
  tearDown(() => fixture.dispose());

  Future<LocalSnapshot> convert(Map<String, Object?> values) =>
      store.migrate(() async => LegacySnapshot(values,
          installation: InstallationEvidence.verifiedLegacy));

  test('inaccessible storage blocks preference access', () async {
    await expectLater(fixture.open(LockedStorage()).migrate(
        () => fail('Cannot establish generation absence')),
        throwsA(isA<FileSystemException>()));
    expect(await fixture.state.exists(), isFalse);
  });

  test('wrapped v4 keeps explicit empty baseline distinct from absence', () async {
    final rows = decodeCruisePersistenceData([cruise()]).cruises;
    final migrated = await convert({
      cruiseKey: jsonEncode(cruiseStoragePayload(rows)),
      baselineKey: jsonEncode(cruiseStoragePayload([])),
      documentKey: '{"records":[]}',
    });
    expect(migrated.cruises, rows);
    expect(migrated.cruiseState['migration']['legacyBaseline'], isEmpty);
    expect(migrated.cruiseState['pending'].single['operation'], 'noBaseline');
  });

  test('frozen SharedPreferences, complete graph and unresolved inventory', () async {
    final values = legacy()
      ..[oldKey] = 'ignored'
      ..[oldBaselineKey] = 'ignored'
      ..['unrelated'] = true;
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    await fixture.put('a');
    await fixture.put('extra');
    final initial = await store.migrate(() => LegacySnapshot.capture(prefs,
        installation: InstallationEvidence.verifiedLegacy));
    final result = await fixture.open().read();
    expect(result.cruiseState, initial.cruiseState);
    expect(result.documentState, initial.documentState);
    expect(result.cruiseState['schemaVersion'], 5);
    expect(result.documentState['schemaVersion'], 1);
    expect(result.cruiseState['storageVersion'], 1);
    expect(result.documentState['storageVersion'], 1);
    final row = result.cruises.single;
    expect(row, decodeCruisePersistenceData([cruise()]).cruises.single);
    expect(row.locations.single.id, row.excursions.single.locationId);
    expect(row.excursions.single.stops.single.visited, isTrue);
    expect(row.excursions.single.updatedAtUtc, DateTime.parse(timestamp));
    expect(row.route.last.deletedAtUtc, DateTime.parse(timestamp));
    expect(row.travel.single.id, 'train');
    expect(row.updatedAtUtc, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
    final baseline = result.cruiseState['migration']['legacyBaseline'].single;
    expect(baseline['title'], 'Prior');
    expect(baseline['updatedAtUtc'], isNull);
    expect(result.cruiseState['pending'].single['operation'], 'divergent');
    expect(result.cruiseState['remotes'], isEmpty);
    final docs = result.documentState;
    expect(result.records.first.toJson(), document('a').toJson());
    expect(docs['decisions'].single['confirmedUtc'], isNull);
    expect(docs['decisions'].single['action'], 'delete');
    final owners = docs['owners'] as List;
    expect(owners.map((row) => row['type']).toSet(),
        {'cruise', 'travel', 'excursion', 'portCall', 'seaDay'});
    expect(owners.where((row) => row['historical'] == true), hasLength(2));
    expect(owners.singleWhere((row) => row['unresolved'] == true)['document'], 'unknown');
    expect((docs['inventory'] as List).map((row) => row['status']),
        ['verified', 'missing', 'unclaimed']);
    expect((docs['pending'] as List).map((row) => row['operation']),
        containsAll(['missingMetadata', 'unclaimed', 'missing']));
    expect(await fixture.original('extra').readAsBytes(), content);
    expect(await fixture.original('b').exists(), isFalse);
    await prefs.reload();
    expect({for (final key in prefs.getKeys()) key: prefs.get(key)}, values);
    for (final name in ['cruises', 'documents']) {
      final text = await fixture.file(result.commitId, name).readAsString();
      expect(text, contains('\n  "storageVersion"'));
      expect(jsonDecode(text)['commitId'], result.commitId);
    }
  });

  for (final shape in ['list', 'wrapper', 'single', 'keyed']) {
    test('verified v1 fallback with $shape and an advanced baseline', () async {
      final local = cruise();
      final data = switch (shape) {
        'single' => local,
        'keyed' => {'root': local},
        'wrapper' => {'schemaVersion': 2, 'cruises': [local]},
        _ => [local],
      };
      final saved = await convert({
        oldKey: jsonEncode(data),
        oldBaselineKey: jsonEncode([cruise(), {
          'id': 'elsewhere', 'title': 'Only in baseline',
          'period': local['period'], 'ship': local['ship'],
        }]),
        documentKey: '{"records":[]}',
      });
      final migration = saved.cruiseState['migration'];
      expect(migration['legacyBaseline'].first['updatedAtUtc'],
          '1970-01-01T00:00:00.000Z');
      expect(saved.cruiseState['pending'].last['operation'], 'baselineOnly');
      expect(saved.cruises.single.id, 'root');
      expect(saved.records, isEmpty);
    });
  }

  for (final key in [cruiseKey, baselineKey, documentKey]) {
    test('invalid $key never falls back or publishes', () async {
      for (final bad in [null, 8, '', '{', '{}', '{"schemaVersion":8,"cruises":[]}',
        '{"cruises":[{}],"cruises":[]}', '{"records":[{}],"records":[]}']) {
        final values = <String, Object?>{
          ...legacy(), oldKey: '[]', oldBaselineKey: '[]', key: bad,
        };
        await expectLater(convert(values), throwsA(anyOf(
          isA<FormatException>(), isA<RemoteCruiseSchemaTooNewException>(),
        )));
        expect(await fixture.state.exists(), isFalse);
        expect(values[key], bad);
      }
    });
  }

  test('verified installation is required even if every key is absent', () async {
    for (final evidence in [InstallationEvidence.unknown,
      InstallationEvidence.verifiedLegacy]) {
      await expectLater(store.migrate(() async =>
          LegacySnapshot({}, installation: evidence)), throwsFormatException);
    }
    await expectLater(convert({baselineKey: '[]'}), throwsFormatException);
    await expectLater(convert({cruiseKey: '[]'}), throwsFormatException);
    await expectLater(store.migrate(() async =>
        throw const FileSystemException('Locked')), throwsA(isA<FileSystemException>()));
    final fresh = await store.migrate(() async => LegacySnapshot({},
        installation: InstallationEvidence.verifiedFresh));
    expect(fresh.cruises, isEmpty);
    expect(fresh.records, isEmpty);
    expect(fresh.documentState['pending'], isEmpty);
  });

  test('existing original contradicts fresh installation evidence', () async {
    await fixture.put('a');
    await expectLater(store.migrate(() async => LegacySnapshot({},
        installation: InstallationEvidence.verifiedFresh)), throwsFormatException);
    expect(await fixture.state.exists(), isFalse);
  });

  test('wrong length and equal-length hash mismatch leave originals untouched', () async {
    for (final bytes in [[0], [1, 3, 5, 6]]) {
      await fixture.put('a', bytes);
      await expectLater(store.migrate(source), throwsFormatException);
      expect(await fixture.original('a').readAsBytes(), bytes);
      expect(await fixture.state.exists(), isFalse);
    }
  });

  test('changed source before readiness prevents publication, then retries safely', () async {
    var reads = 0;
    await expectLater(store.migrate(() async {
      final values = legacy();
      if (++reads > 1) values[cruiseKey] = '[]';
      return LegacySnapshot(values, installation: InstallationEvidence.verifiedLegacy);
    }), throwsFormatException);
    expect(await fixture.technical('current').exists(), isFalse);
    final first = await fixture.open().migrate(source);
    final updated = await store.commit(expectedRevision: first.revision, change: (draft) {
      draft.cruises[0] = draft.cruises.first.copyWith(title: 'Newer');
    });
    final next = await fixture.open().migrate(() => fail('Must not reread legacy'));
    expect(next.commitId, updated.commitId);
    expect(next.cruises.single.title, 'Newer');
  });
}
