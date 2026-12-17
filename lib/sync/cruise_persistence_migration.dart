import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/cruise.dart';
import '../models/cruise_location.dart';
import '../models/excursion.dart';
import '../models/excursions/cash_currency_preference.dart';
import '../models/excursions/excursion_payment_method.dart';
import '../models/excursions/excursion_payment_mode.dart';
import '../models/excursions/excursion_payment_trigger.dart';
import '../models/route/port_call_item.dart';
import '../models/route/route_item.dart';
import '../models/route/sea_day_item.dart';
import '../models/sync_metadata.dart';
import '../models/travel/base_travel.dart';
import '../models/travel/cruise_check_in_item.dart';
import '../models/travel/cruise_check_out_item.dart';
import '../models/travel/flight_item.dart';
import '../models/travel/hotel_item.dart';
import '../models/travel/rental_car_item.dart';
import '../models/travel/train_item.dart';
import '../models/travel/transfer_item.dart';

const int currentCruiseSchemaVersion = 4;

// Keep the existing exception and sync failure path for unsupported versions.
class RemoteCruiseSchemaTooNewException implements Exception {
  const RemoteCruiseSchemaTooNewException({
    required this.remoteSchemaVersion,
    required this.supportedSchemaVersion,
  });

  final int remoteSchemaVersion;
  final int supportedSchemaVersion;

  @override
  String toString() => 'Remote cruise schema version $remoteSchemaVersion is '
      'newer than supported version $supportedSchemaVersion. Sync aborted.';
}

class MigratedCruiseData {
  final List<Cruise> cruises;
  final bool wasMigrated;

  const MigratedCruiseData(this.cruises, this.wasMigrated);
}

MigratedCruiseData decodeCruisePersistenceData(dynamic decoded) {
  final wrapper = decoded is List
      ? <String, dynamic>{'schemaVersion': 1, 'cruises': decoded}
      : _requireObject(decoded, 'cruise payload');
  final version = wrapper.containsKey('schemaVersion')
      ? wrapper['schemaVersion']
      : 1;
  if (version is! int || version < 1) {
    throw const FormatException('Invalid cruise schema version');
  }
  if (version > currentCruiseSchemaVersion) {
    throw RemoteCruiseSchemaTooNewException(
      remoteSchemaVersion: version,
      supportedSchemaVersion: currentCruiseSchemaVersion,
    );
  }
  // Work on a detached document; callers may retain the raw remote for backup.
  final data = jsonDecode(jsonEncode(wrapper)) as Map<String, dynamic>;
  final rows = data['cruises'];
  if (rows is! List) {
    throw const FormatException('Missing cruise collection');
  }
  // Check every record before migration or tolerant readers can erase evidence.
  _validateCruiseStructure(rows, version);
  for (var step = version; step < currentCruiseSchemaVersion; step++) {
    switch (step) {
      case 1:
        // Historical optional fields are handled by the existing model readers.
        break;
      case 2:
        // V3 sync timestamps are normalized below using the existing helper.
        break;
      case 3:
        for (final raw in rows) {
          _migrateLocationsV3ToV4(raw as Map<String, dynamic>);
        }
        break;
    }
    data['schemaVersion'] = step + 1;
  }
  var cruises = rows
      .map((e) => Cruise.fromMap(Map<String, dynamic>.from(e as Map)))
      .toList(growable: false);
  if (version < 3) {
    cruises = normalizeCruisePersistenceData(
      cruises,
      // Identical old local/remote/baseline data must normalize identically.
      nowUtc: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
  // Migration can introduce new location IDs into the shared store index.
  validateCruiseSnapshot(cruises);
  return MigratedCruiseData(cruises, version < currentCruiseSchemaVersion);
}

Map<String, dynamic> _requireObject(
  Object? value,
  String name, [
  List<String> stringFields = const [],
]) {
  if (value is! Map<String, dynamic>) {
    throw FormatException('Expected an object for $name');
  }
  for (final field in stringFields) {
    if (value[field] is! String) {
      throw FormatException('Expected a string for $name.$field');
    }
  }
  return value;
}

// Wire names used by travelItemFromMap, including the lowercase check-in/out.
const _travelTypes = {
  'flight', 'train', 'transfer', 'rentalCar', 'hotel',
  'cruisecheckin', 'cruisecheckout',
};
final _locationTypes = CruiseLocationType.values.asNameMap();
final _paymentModes = ExcursionPaymentMode.values.asNameMap();
final _paymentTriggers =
    ExcursionPaymentTrigger.values.map(excursionPaymentTriggerToString).toSet();
final _cashPreferences =
    CashCurrencyPreference.values.map(cashCurrencyPreferenceToString).toSet();
final _paymentMethods =
    ExcursionPaymentMethod.values.map(excursionPaymentMethodToString).toSet();

void _claimId(Set<String> ids, String id) {
  // Match exact lookup keys, including case and historical non-UUID IDs.
  if (id.trim().isEmpty || !ids.add(id)) {
    throw const FormatException('Blank or duplicate entity ID');
  }
}

void _validateDates(Map<String, dynamic> row, List<String> fields) {
  for (final field in fields) {
    final value = row[field];
    if (value != null &&
        (value is! String || tryParsePersistedDateTime(value) == null)) {
      throw FormatException('Invalid date for $field');
    }
  }
}

void _validateCruiseStructure(List<dynamic> rows, int version) {
  // V1–V3 may omit child collections. An explicit null is never a list.
  final legacy = version < 4;
  final ids = <String>{};

  Map<String, dynamic> entity(Object? raw, String name, List<String> fields) {
    final row = _requireObject(raw, name, fields);
    _claimId(ids, row['id'] as String);
    // Migration uses deletion times before the strict sync timestamp reader.
    if (legacy) readNullableUtcDateTime(row, 'deletedAtUtc');
    return row;
  }

  List<dynamic> collection(Map<String, dynamic> owner, String key) {
    if (legacy && !owner.containsKey(key)) {
      return const [];
    }
    final value = owner[key];
    if (value is! List) {
      throw FormatException('Expected a list for $key');
    }
    return value;
  }

  void validateDocumentIds(Map<String, dynamic> owner) {
    for (final id in collection(owner, 'documentIds')) {
      if (id is! String || id.trim().isEmpty) {
        throw const FormatException('Invalid documentIds entry');
      }
    }
  }

  for (final row in rows) {
    final cruise = entity(row, 'cruise', const ['id', 'title']);
    _requireObject(cruise['ship'], 'ship', const ['name']);
    const bounds = ['start', 'end'];
    _validateDates(_requireObject(cruise['period'], 'period', bounds), bounds);
    validateDocumentIds(cruise);

    for (final raw in collection(cruise, 'locations')) {
      final location = entity(raw, 'location', const ['id', 'name']);
      if (!_locationTypes.containsKey(location['type'])) {
        throw const FormatException('Invalid location type');
      }
    }
    for (final raw in collection(cruise, 'route')) {
      final item = entity(raw, 'route item', const ['id', 'date']);
      _validateDates(item, const ['date']);
      if (item['type'] != 'port' && item['type'] != 'sea') {
        throw const FormatException('Invalid route item type');
      }
      if (item['type'] == 'port') {
        _validateDates(item, const ['arrival', 'departure', 'allAboard']);
        final locationId = item['locationId'];
        if ((!legacy || locationId != null) && locationId is! String) {
          throw const FormatException('Expected a string for port.locationId');
        }
        if (legacy && item['portName'] is! String?) {
          throw const FormatException('Invalid legacy portName');
        }
      }
      validateDocumentIds(item);
    }
    for (final raw in collection(cruise, 'travel')) {
      final item = entity(raw, 'travel item', const ['id', 'start']);
      _validateDates(item, const ['start', 'end']);
      if (!_travelTypes.contains(item['type'])) {
        throw const FormatException('Invalid travel item type');
      }
      if (item['type'] == 'hotel' && item['name'] is! String) {
        throw const FormatException('Expected a string for hotel.name');
      }
      validateDocumentIds(item);
    }
    for (final raw in collection(cruise, 'excursions')) {
      final excursion = entity(
        raw, 'excursion', const ['id', 'title', 'date'],
      );
      _validateDates(excursion, const ['date']);
      if (excursion['locationId'] is! String?) {
        throw const FormatException('Invalid excursion location reference');
      }
      if (legacy && excursion['port'] is! String?) {
        throw const FormatException('Invalid legacy excursion port');
      }
      validateDocumentIds(excursion);
      final stopIds = <String>{};
      for (final stop in collection(excursion, 'stops')) {
        final entry = _requireObject(stop, 'stop', const ['id', 'name']);
        _claimId(stopIds, entry['id'] as String);
        if (entry.containsKey('visited') && entry['visited'] is! bool) {
          throw const FormatException('Invalid stop visit flag');
        }
      }
      final plan = excursion['paymentPlan'];
      if (plan == null) continue;
      final paymentPlan = _requireObject(plan, 'paymentPlan');
      if ((!legacy || paymentPlan.containsKey('mode')) &&
          !_paymentModes.containsKey(paymentPlan['mode'])) {
        throw const FormatException('Invalid payment mode');
      }
      for (final entry in collection(paymentPlan, 'parts')) {
        final part = _requireObject(entry, 'payment part');
        if ((!legacy || part.containsKey('trigger')) &&
            !_paymentTriggers.contains(part['trigger'])) {
          throw const FormatException('Invalid payment trigger');
        }
        final preference = part['cashCurrencyPreference'];
        if (preference != null && !_cashPreferences.contains(preference)) {
          throw const FormatException('Invalid cash currency preference');
        }
        if ((!legacy || part.containsKey('isPaid')) && part['isPaid'] is! bool) {
          throw const FormatException('Invalid payment status');
        }
        _validateDates(part, const ['dueDate', 'paidOn']);
        if (part['amount'] is! num) {
          throw const FormatException('Expected a number for payment part amount');
        }
        for (final method in collection(part, 'paymentMethods')) {
          if (!_paymentMethods.contains(method)) {
            throw const FormatException('Invalid paymentMethods entry');
          }
        }
      }
    }
  }
}

Map<String, dynamic> cruiseStoragePayload(List<Cruise> cruises) {
  validateCruiseSnapshot(cruises);
  return {
    'schemaVersion': currentCruiseSchemaVersion,
    'cruises': cruises.map((c) => c.toMap()).toList(growable: false),
  };
}

void _migrateLocationsV3ToV4(Map<String, dynamic> cruise) {
  final locations = <Map<String, dynamic>>[
    for (final raw in cruise['locations'] as List? ?? const [])
      Map<String, dynamic>.from(raw as Map),
  ];
  final existingIds = locations.map((location) => location['id']).toSet();
  String resolve(String name, String type, String originId) {
    final key = name.trim().toLowerCase();
    final matches = locations.where((location) =>
        location['deletedAtUtc'] == null &&
        (location['name'] as String).trim().toLowerCase() == key).toList();
    if (key.isNotEmpty && matches.length == 1) {
      return matches.single['id'] as String;
    }
    // UUID v5 is stable across devices and repeated migrations of a baseline.
    // Empty names are kept separate, using the originating entity's ID.
    final id = const Uuid().v5(Namespace.url.value,
        jsonEncode(['cruise-location-v4', cruise['id'],
          key.isEmpty || matches.length > 1 ? originId : key]));
    if (locations.any((location) => location['id'] == id)) {
      throw const FormatException('Ambiguous migrated location identity');
    }
    locations.add({
      'id': id,
      'name': name,
      'type': type,
      'updatedAtUtc': null,
      'deletedAtUtc': null,
    });
    return id;
  }

  for (final raw in cruise['route'] as List? ?? const []) {
    final item = raw as Map<String, dynamic>;
    if (item['type'] != 'port') continue;
    item['locationId'] ??= resolve(
      item['portName'] as String? ?? '', 'port', 'route:${item['id']}',
    );
    item.remove('portName');
  }
  for (final raw in cruise['excursions'] as List? ?? const []) {
    final item = raw as Map<String, dynamic>;
    final name = item['port'] as String?;
    if (item['locationId'] == null && name != null && name.isNotEmpty) {
      item['locationId'] = resolve(name, 'stopPoint', 'excursion:${item['id']}');
    }
    item.remove('port');
  }
  // A place introduced solely for deleted records must not appear as an active
  // choice. Keep the tombstone and its references for the normal merge rules.
  final references = <Map<String, dynamic>>[
    for (final raw in cruise['route'] as List? ?? const [])
      if ((raw as Map)['type'] == 'port') raw as Map<String, dynamic>,
    for (final raw in cruise['excursions'] as List? ?? const [])
      raw as Map<String, dynamic>,
  ];
  for (final location in locations) {
    if (existingIds.contains(location['id'])) continue;
    final refs = references.where((item) => item['locationId'] == location['id']);
    if (refs.isNotEmpty && refs.every((item) =>
        item['deletedAtUtc'] != null || cruise['deletedAtUtc'] != null)) {
      final deletions = refs.map((item) => DateTime.parse(
          (item['deletedAtUtc'] ?? cruise['deletedAtUtc']) as String).toUtc())
          .toList()..sort();
      location['deletedAtUtc'] = deletions.last.toIso8601String();
      location['updatedAtUtc'] = location['deletedAtUtc'];
    }
  }
  cruise['locations'] = locations;
}

/// Validate a complete candidate before indexing, merging or writing it.
void validateCruiseSnapshot(Iterable<Cruise> cruises) {
  final ids = <String>{};
  for (final cruise in cruises) {
    _claimId(ids, cruise.id);
    for (final location in cruise.locations) {
      _claimId(ids, location.id);
    }
    for (final item in cruise.route) {
      _claimId(ids, item.id);
    }
    for (final item in cruise.travel) {
      _claimId(ids, item.id);
      if (item.price?.isFinite == false) {
        throw const FormatException('Invalid travel price');
      }
    }
    for (final excursion in cruise.excursions) {
      _claimId(ids, excursion.id);
      final stopIds = <String>{};
      for (final stop in excursion.stops) {
        _claimId(stopIds, stop.id);
      }
      if (excursion.price?.isFinite == false ||
          excursion.paymentPlan?.parts.any((p) => !p.amount.isFinite) == true) {
        throw const FormatException('Invalid excursion price or payment');
      }
    }
  }
  validateCruiseLocations(cruises);
}

void validateCruiseLocations(Iterable<Cruise> cruises) {
  for (final cruise in cruises) {
    final byId = {for (final location in cruise.locations) location.id: location};
    if (byId.length != cruise.locations.length || byId.containsKey('')) {
      throw const FormatException('Invalid location IDs');
    }
    void check(String? id, DateTime? deletedAtUtc, {bool requireLocation = false}) {
      if (id == null && !requireLocation) return; // Existing unnamed excursion draft.
      final location = byId[id];
      if (location == null ||
          (cruise.deletedAtUtc == null && deletedAtUtc == null &&
              location.deletedAtUtc != null)) {
        throw const FormatException('Invalid location reference');
      }
    }
    for (final item in cruise.route.whereType<PortCallItem>()) {
      check(item.locationId, item.deletedAtUtc, requireLocation: true);
    }
    for (final excursion in cruise.excursions) {
      check(excursion.locationId, excursion.deletedAtUtc);
    }
  }
}

List<Cruise> normalizeCruisePersistenceData(
  List<Cruise> cruises, {
  required DateTime nowUtc,
}) {
  return List<Cruise>.unmodifiable(
    cruises.map((cruise) => _normalizeCruise(cruise, nowUtc: nowUtc)),
  );
}

Cruise _normalizeCruise(Cruise cruise, {required DateTime nowUtc}) {
  return cruise.copyWith(
    updatedAtUtc: cruise.updatedAtUtc ?? nowUtc,
    deletedAtUtc: cruise.deletedAtUtc,
    excursions: List<Excursion>.unmodifiable(
      cruise.excursions
          .map((excursion) => _normalizeExcursion(excursion, nowUtc: nowUtc)),
    ),
    travel: List<TravelItem>.unmodifiable(
      cruise.travel.map((item) => _normalizeTravelItem(item, nowUtc: nowUtc)),
    ),
    route: List<RouteItem>.unmodifiable(
      cruise.route.map((item) => _normalizeRouteItem(item, nowUtc: nowUtc)),
    ),
  );
}

Excursion _normalizeExcursion(Excursion excursion, {required DateTime nowUtc}) {
  return excursion.copyWith(
    updatedAtUtc: excursion.updatedAtUtc ?? nowUtc,
    deletedAtUtc: excursion.deletedAtUtc,
  );
}

TravelItem _normalizeTravelItem(TravelItem item, {required DateTime nowUtc}) {
  final updatedAtUtc = item.updatedAtUtc ?? nowUtc;
  final deletedAtUtc = item.deletedAtUtc;

  if (item is FlightItem) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }
  if (item is TrainItem) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }
  if (item is TransferItem) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }
  if (item is RentalCarItem) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }
  if (item is HotelItem) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }
  if (item is CruiseCheckIn) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }
  if (item is CruiseCheckOut) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }

  throw UnsupportedError('Unsupported travel item type: ${item.runtimeType}');
}

RouteItem _normalizeRouteItem(RouteItem item, {required DateTime nowUtc}) {
  final updatedAtUtc = item.updatedAtUtc ?? nowUtc;
  final deletedAtUtc = item.deletedAtUtc;

  if (item is SeaDayItem) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }
  if (item is PortCallItem) {
    return item.copyWith(
      updatedAtUtc: updatedAtUtc,
      deletedAtUtc: deletedAtUtc,
    );
  }

  throw UnsupportedError('Unsupported route item type: ${item.runtimeType}');
}
