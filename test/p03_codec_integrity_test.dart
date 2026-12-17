import 'dart:convert';

import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/travel/base_travel.dart';
import 'package:cruiseplanner/models/travel/factory.dart';
import 'package:cruiseplanner/sync/cruise_persistence_migration.dart';
import 'package:cruiseplanner/sync/cruise_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cruise_location_migration_test.dart' show legacyLocationPayload;
import 'p03_cruise_json_structure_test.dart' show cruiseCodecPayload;

typedef _Json = Map<String, dynamic>;

_Json _row(_Json input) => input['cruises'][0];
_Json _tour(_Json row) => row['excursions'][0];
_Json _plan(_Json row) => _tour(row)['paymentPlan'];
_Json _part(_Json row) => _plan(row)['parts'][0];

void main() {
  group('identity before migration and indexing', () {
    for (final (name, select) in <(String, _Json Function(_Json))>[
      ('cruise', (row) => row),
      ('route', (row) => row['route'][0]),
      ('travel', (row) => row['travel'][0]),
      ('excursion', _tour),
      ('stop', (row) => _tour(row)['stops'][0]),
      ('location', (row) => row['locations'][0]),
    ]) {
      test('rejects a blank $name ID', () {
        final input = cruiseCodecPayload();
        final row = _row(input);
        select(row)['id'] = '  ';
        // Keep the link resolvable so the existing graph check cannot mask it.
        if (name == 'location') row['route'][1]['locationId'] = '  ';
        expect(() => decodeCruisePersistenceData(input), throwsFormatException);
      });
    }

    for (final (name, change) in <(String, void Function(_Json))>[
      ('sea day and port call', (row) => row['route'][1]['id'] = 'sea'),
      ('two hotel records', (row) {
        final hotel = row['travel'][0] as _Json;
        row['travel'] = [hotel, {...hotel, 'name': 'Different hotel'}];
      }),
      ('stops within one excursion', (row) {
        _tour(row)['stops'] = [
          _tour(row)['stops'][0],
          {'id': 'stop', 'name': 'Another stop'},
        ];
      }),
      ('location and travel item', (row) => row['travel'][0]['id'] = 'place'),
      ('cruise and excursion', (row) => row['id'] = 'tour'),
    ]) {
      test('rejects a shared ID for $name', () {
        final input = cruiseCodecPayload();
        change(_row(input));
        expect(() => decodeCruisePersistenceData(input), throwsFormatException);
      });
    }

    test('rejects a collision with a deterministically generated location', () {
      final input = legacyLocationPayload();
      final migrated = decodeCruisePersistenceData(input).cruises.single;
      _row(input)['excursions'][2]['id'] = migrated.locations.first.id;
      final before = jsonEncode(input);
      expect(() => decodeCruisePersistenceData(input), throwsFormatException);
      expect(jsonEncode(input), before);
    });

    test('rejects conflicting cruise roots even without children', () {
      final input = cruiseCodecPayload();
      final root = _emptyRoot(_row(input));
      input['cruises'] = [root, {...root, 'title': 'Other cruise'}];
      expect(() => decodeCruisePersistenceData(input), throwsFormatException);
    });

    test('a location cannot shadow an item from another cruise', () {
      final input = cruiseCodecPayload();
      final first = _row(input);
      input['cruises'] = [
        first,
        {
          ..._emptyRoot(first),
          'id': 'other',
          'locations': [
            {'id': 'visit', 'name': 'Other port', 'type': 'port'},
          ],
        },
      ];
      expect(() => decodeCruisePersistenceData(input), throwsFormatException);
    });

    test('serialization checks the full snapshot including tombstones', () {
      final original = Cruise.fromMap(_row(cruiseCodecPayload()));
      final other = Cruise.fromMap(_emptyRoot(original.toMap()));
      expect(
        () => cruiseStoragePayload([original, other.copyWith(id: 'hidden')]),
        throwsFormatException,
      );
    });

    test('reconciliation rejects duplicates before a map can hide one', () {
      final root = Cruise.fromMap(_emptyRoot(_row(cruiseCodecPayload())));
      expect(
        () => CruiseSyncService.reconcileLocalChanges(
          syncInput: [root],
          currentLocal: [root.copyWith(title: 'Lost edit'), root],
          synced: [root],
        ),
        throwsFormatException,
      );
    });

    test('individually valid snapshots cannot merge into an ambiguous index', () {
      final local = Cruise.fromMap(_row(cruiseCodecPayload()));
      final remote = Cruise.fromMap(_emptyRoot(local.toMap()));
      expect(
        () => CruiseSyncService.reconcileLocalChanges(
          syncInput: [],
          currentLocal: [local],
          synced: [remote.copyWith(id: 'tour')],
        ),
        throwsFormatException,
      );
    });

    test('keeps historical IDs, shared external links and scoped stop IDs', () {
      final input = cruiseCodecPayload();
      final row = _row(input)..['id'] = '1762600000000';
      for (final owner in _owners(row)) {
        owner['documentIds'] = ['unresolved', 'shared-file'];
      }
      row['excursions'][1]['stops'] = [
        {'id': 'stop', 'name': 'Historical stop'},
      ];
      final cruise = decodeCruisePersistenceData(input).cruises.single;
      expect(cruise.id, '1762600000000');
      expect(cruise.excursions.map((e) => e.stops.single.id), ['stop', 'stop']);
      final saved = cruiseStoragePayload([cruise]);
      for (final owner in _owners(_row(saved))) {
        expect(owner['documentIds'], ['unresolved', 'shared-file']);
      }
      expect(decodeCruisePersistenceData(saved).cruises, [cruise]);
    });

    test('only historical visits may reference a deleted location', () {
      final input = cruiseCodecPayload();
      final row = _row(input);
      const deleted = '2024-02-29T02:00:00+02:00';
      row['locations'][0]['deletedAtUtc'] = deleted;
      expect(() => decodeCruisePersistenceData(input), throwsFormatException);
      row['route'][1]['deletedAtUtc'] = deleted;
      final cruise = decodeCruisePersistenceData(input).cruises.single;
      expect(cruise.locations.single.deletedAtUtc, DateTime.utc(2024, 2, 29));
      expect(cruise.route.last.deletedAtUtc, cruise.locations.single.deletedAtUtc);
      expect(cruise.route.last.toMap()['locationId'], cruise.locations.single.id);
    });
  });

  group('payment history and timestamps', () {
    test('only legacy plans may omit mode, trigger or payment status', () {
      for (final field in ['mode', 'trigger', 'isPaid']) {
        final input = cruiseCodecPayload();
        final row = _row(input);
        _part(row)['paidOn'] = '2026-01-02T00:00:00Z';
        (field == 'mode' ? _plan(row) : _part(row)).remove(field);
        expect(() => decodeCruisePersistenceData(input), throwsFormatException,
            reason: field);
        input['schemaVersion'] = 3;
        final cruise = decodeCruisePersistenceData(input).cruises.single;
        expect(cruise.excursions.first.hasRecordedPayments, isTrue);
        final saved = _row(cruiseStoragePayload([cruise]));
        expect(_part(saved)['paidOn'], '2026-01-02T00:00:00.000Z');
      }
    });

    test('offset conversion keeps every representable fractional digit', () {
      final input = cruiseCodecPayload();
      final row = _row(input);
      row['updatedAtUtc'] = '20240229T233000,1234560-0330';
      final data = decodeCruisePersistenceData(input);
      final saved = _row(cruiseStoragePayload(data.cruises));
      expect(saved['updatedAtUtc'], '2024-03-01T03:00:00.123456Z');
      row['updatedAtUtc'] = '2024-03-01T03:00:00.1234567Z';
      expect(() => decodeCruisePersistenceData(input), throwsFormatException);
    });

    for (final (name, change) in <(String, void Function(_Json))>[
      ('unknown mode', (row) => _plan(row)['mode'] = 'unsupported'),
      ('null mode', (row) => _plan(row)['mode'] = null),
      ('unknown trigger', (row) => _part(row)['trigger'] = 'later'),
      ('null trigger', (row) => _part(row)['trigger'] = null),
      ('unknown cash preference', (row) {
        _part(row)['paymentMethods'] = ['cash'];
        _part(row)['cashCurrencyPreference'] = 'other';
      }),
      ('null paid flag', (row) => _part(row)['isPaid'] = null),
      ('invalid payment date', (row) => _part(row)['paidOn'] = '2026-02-29'),
      ('non-string deletion', (row) => row['deletedAtUtc'] = true),
      ('empty location deletion', (row) => row['locations'][0]['deletedAtUtc'] = ''),
      ('malformed travel update', (row) => row['travel'][0]['updatedAtUtc'] = 'bad'),
      ('route time overflow', (row) => row['route'][0]['date'] = '2026-03-02T25:00Z'),
      ('invalid period end', (row) => row['period']['end'] = '2026-04-31'),
    ]) {
      test('rejects $name before normalization', () {
        final input = cruiseCodecPayload();
        change(_row(input));
        expect(() => decodeCruisePersistenceData(input), throwsFormatException);
      });
    }

    test('an unknown trigger also blocks legacy migration', () {
      final input = cruiseCodecPayload()..['schemaVersion'] = 2;
      _part(_row(input))['trigger'] = 'later';
      expect(() => decodeCruisePersistenceData(input), throwsFormatException);
    });

    test('legacy omissions keep payment history and nullable preferences', () {
      final input = cruiseCodecPayload()..['schemaVersion'] = 2;
      final row = _row(input);
      _plan(row).remove('mode');
      _part(row)
        ..remove('trigger')
        ..remove('paymentMethods')
        ..['cashCurrencyPreference'] = null
        ..['paidOn'] = '2026-01-02T02:00:00+02:00';
      final data = decodeCruisePersistenceData(input);
      final saved = _row(cruiseStoragePayload(data.cruises));
      expect(_plan(saved)['mode'], 'fullOnBooking');
      expect(_part(saved)['trigger'], 'onBooking');
      expect(_part(saved)['paymentMethods'], isEmpty);
      expect(_part(saved)['cashCurrencyPreference'], isNull);
      expect(_part(saved)['isPaid'], isTrue);
      expect(_part(saved)['paidOn'], '2026-01-02T00:00:00.000Z');
    });

    test('editing a title retains paid and outstanding parts exactly', () {
      final input = cruiseCodecPayload();
      final row = _row(input);
      _tour(row)['price'] = 35.25;
      _plan(row)['mode'] = 'depositAndRestDate';
      _part(row)
        ..['paidOn'] = '2026-01-02T10:00:00.123456Z'
        ..['dueDate'] = null
        ..['cashCurrencyPreference'] = null;
      _plan(row)['parts'] = [
        _part(row),
        {
          'trigger': 'beforeDate', 'amount': 25.25, 'isPaid': false,
          'dueDate': '2026-02-01T00:00:00.000Z', 'paidOn': null,
          'paymentMethods': ['cash', 'creditCard'],
          'cashCurrencyPreference': 'localOrHome',
        },
      ];
      final cruise = decodeCruisePersistenceData(input).cruises.single;
      final tour = cruise.excursions.first.copyWith(title: 'Edited');
      expect(tour.hasRecordedPayments, isTrue);
      expect(tour.paymentPlan!.paidAmount, 10);
      expect(tour.paymentPlan!.openAmount, 25.25);
      final edited = cruise.copyWith(excursions: [tour, cruise.excursions.last]);
      final saved = cruiseStoragePayload([edited]);
      expect(_plan(_row(saved)), _plan(row));
      expect(decodeCruisePersistenceData(saved).cruises.single, edited);
    });
  });

  test('persistence and the factory agree on all travel wire types', () {
    const types = {
      'flight': TravelKind.flight,
      'train': TravelKind.train,
      'transfer': TravelKind.transfer,
      'rentalCar': TravelKind.rentalCar,
      'hotel': TravelKind.hotel,
      'cruisecheckin': TravelKind.cruiseCheckIn,
      'cruisecheckout': TravelKind.cruiseCheckOut,
    };
    expect(types.values, unorderedEquals(TravelKind.values));
    for (final entry in types.entries) {
      final input = cruiseCodecPayload();
      final travel = _row(input)['travel'][0] as _Json;
      travel['type'] = entry.key;
      if (entry.value != TravelKind.hotel) travel.remove('name');
      final expected = travelItemFromMap(travel);
      expect(expected.kind, entry.value, reason: entry.key);
      final decoded = decodeCruisePersistenceData(input).cruises;
      expect(decoded.single.travel.single, expected, reason: entry.key);
      final saved = _row(cruiseStoragePayload(decoded));
      expect(saved['travel'][0]['type'], entry.key);
    }
  });
}

_Json _emptyRoot(_Json row) => {
  ...row, 'route': [], 'travel': [], 'locations': [], 'excursions': [],
};

List<_Json> _owners(_Json row) => [
  row, ...row['route'], ...row['travel'], ...row['excursions'],
];
