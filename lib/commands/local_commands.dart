import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/cruise.dart';
import '../models/cruise_location.dart';
import '../models/documents/document_ids.dart';
import '../models/documents/document_record.dart';
import '../models/excursion.dart';
import '../models/excursions/excursion_payment_plan.dart';
import '../models/excursions/excursion_stop.dart';
import '../models/field_change.dart';
import '../models/route/route_item.dart';
import '../models/travel/base_travel.dart';
import '../models/travel/transfer_item.dart' show TransferMode;
import '../persistence/local_persistence.dart';
import '../services/documents/document_import_service.dart';

part 'document_commands.dart';
part 'payment_commands.dart';

typedef _Row = Map<String, dynamic>;

enum Entity {
  cruise(null), excursion('excursions'), location('locations'),
  portCall('route', 'port'), seaDay('route', 'sea'),
  flight('travel', 'flight'), train('travel', 'train'),
  hotel('travel', 'hotel'), transfer('travel', 'transfer'),
  rentalCar('travel', 'rentalCar'), checkIn('travel', 'cruisecheckin'),
  checkOut('travel', 'cruisecheckout'), stop('stops');

  const Entity(this.collection, [this.type]);
  final String? collection;
  final String? type;
}

class Target {
  const Target(this.cruise, this.entity, this.id, {this.excursion});
  const Target.root(String id) : this(id, Entity.cruise, id);

  final String cruise;
  final Entity entity;
  final String id;
  final String? excursion;

  _Row _parent(_Row root) {
    if (root['id'] != cruise) throw StateError('Missing cruise');
    _live(root);
    if (entity != Entity.stop) return root;
    final parent = _find(root['excursions'], excursion);
    _live(parent);
    return parent;
  }

  _Row _resolve(_Row root, {bool deleting = false}) {
    final collection = entity.collection;
    final row = collection == null ? root : _find(_parent(root)[collection], id);
    if (row['id'] != id || root['id'] != cruise ||
        (entity.type != null && entity.type != row['type'])) {
      throw StateError('Unexpected command target');
    }
    if (!deleting) _live(row);
    return row;
  }

  _Row _from(LocalSnapshot snapshot) =>
      _resolve(_find(snapshot.cruiseState['cruises'], cruise));
}

_Row _find(List<dynamic> rows, String? id) =>
    rows.cast<_Row>().singleWhere((r) => r['id'] == id);

void _live(_Row row) {
  if (row['deletedAtUtc'] != null) throw StateError('Deleted target');
}

enum Field {
  title, cabinNumber, deckNumber, deckname, shipName, operatorName,
  periodStart, periodEnd, date, locationId, meetingPoint, notes, entityName,
  address, visited, arrival, departure, allAboard, start, end, from, to,
  price, currency, recordLocator, company, location, carrier, flightNo,
  mode, locationType;

  (_Row, String) _slot(_Row row) => switch (this) {
    Field.shipName => (row['ship'] as _Row, 'name'),
    Field.operatorName => (row['ship'] as _Row, 'operatorName'),
    Field.periodStart => (row['period'] as _Row, 'start'),
    Field.periodEnd => (row['period'] as _Row, 'end'),
    Field.locationType => (row, 'type'),
    Field.entityName => (row, 'name'),
    _ => (row, name),
  };
}

class LocalCommands {
  LocalCommands(this._store, {required this.origin, DateTime Function()? clock,
      this.confirmLocalDeletion = false}) : _clock = clock ?? DateTime.now {
    if (origin.trim().isEmpty) throw ArgumentError('Missing installation ID');
  }

  final LocalPersistence _store;
  final String origin;
  final DateTime Function() _clock;

  /// Only for a trusted clock and a proven local-only installation.
  final bool confirmLocalDeletion;

  Future<LocalSnapshot> _run(Target target, void Function(_Edit) change,
      {List<StagedOriginal> candidates = const []}) =>
      _store.applyCurrent((base, draft) {
        final edit = _Edit(base, draft, target, _clock().toUtc(), this);
        change(edit);
        return edit.changed;
      }, candidates: candidates);

  Future<LocalSnapshot> create(Target target, Object value) {
    final row = switch (value) {
      Cruise v when target.entity == Entity.cruise => v.toMap(),
      Excursion v when target.entity == Entity.excursion => v.toMap(),
      CruiseLocation v when target.entity == Entity.location => v.toMap(),
      TravelItem v when target.entity.collection == 'travel' => v.toMap(),
      RouteItem v when target.entity.collection == 'route' => v.toMap(),
      ExcursionStop v when target.entity == Entity.stop => v.toMap(),
      _ => throw ArgumentError('Unexpected entity'),
    };
    if (row['id'] != target.id || row['deletedAtUtc'] != null ||
        (target.entity.type != null && target.entity.type != row['type']) ||
        ['excursions', 'travel', 'locations', 'route', 'documentIds', 'stops']
            .any((key) => (row[key] as List?)?.isNotEmpty == true)) {
      throw ArgumentError('Create one live entity at a time');
    }
    return _run(target, (edit) {
      final collection = target.entity.collection;
      final parent = collection == null ? null : target._parent(edit.root);
      final rows = parent == null ? edit.draft.cruises.map((c) => c.toMap())
          : (parent[collection] as List).cast<_Row>();
      if (rows.any((r) => r['id'] == target.id)) {
        final current = target._resolve(edit.root);
        if (_same({...current}..remove('updatedAtUtc'),
            {...row}..remove('updatedAtUtc'))) {
          return;
        }
        throw StateError('Conflicting create');
      }
      if (target.entity == Entity.cruise) {
        edit.root = row;
      } else if (parent != null && collection != null) {
        parent[collection] = [...rows, row];
      } else {
        throw StateError('Invalid child target');
      }
      if (target.entity == Entity.excursion) _validatePayment(row);
      edit.save(parent != null && target.entity == Entity.stop ? parent : row);
    });
  }

  Future<LocalSnapshot> update(Target target, LocalSnapshot original,
      Map<Field, FieldChange<Object>> changes) {
    final fields = Map.of(changes);
    return _run(target, (edit) {
      final row = target._resolve(edit.root);
      final before = target._from(original);
      var dirty = false;
      for (final entry in fields.entries) {
        final field = entry.key;
        if (entry.value.isUnchanged) continue;
        final (dest, key) = field._slot(row);
        if (!dest.containsKey(key) ||
            (field == Field.locationType && target.entity != Entity.location) ||
            (target.entity == Entity.excursion &&
                (field == Field.price || field == Field.currency))) {
          throw ArgumentError('Invalid field for target');
        }
        final value = entry.value.applyTo(null);
        final encoded = _encode(field, value);
        if (dest[key] == encoded) continue;
        if (dest[key] != field._slot(before).$1[key]) {
          throw StateError('Concurrent field edit');
        }
        dest[key] = encoded;
        dirty = true;
      }
      if (dirty) {
        edit.save(target.entity == Entity.stop
            ? target._parent(edit.root) : row);
      }
    });
  }

  Future<LocalSnapshot> delete(Target target) => _run(target, (edit) {
    if (target.entity == Entity.stop) {
      final parent = target._parent(edit.root);
      if (edit.draft.editHistory.any((r) => r['excursion'] == target.excursion &&
          r['stop'] == target.id)) {
        return;
      }
      target._resolve(edit.root);
      parent['stops'] = [
        for (final stop in parent['stops']) if (stop['id'] != target.id) stop,
      ];
      edit.history(parent, {'stop': target.id});
      edit.save(parent);
      return;
    }
    final row = target._resolve(edit.root, deleting: true);
    if (row['deletedAtUtc'] != null) return;
    row['deletedAtUtc'] = edit.now.toIso8601String();
    edit.save(row);
    edit.ownerDeleted();
  });
}

bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

Object? _encode(Field field, Object? value) {
  if (value == null) return null;
  final valid = switch (field) {
    Field.periodStart || Field.periodEnd || Field.start || Field.end ||
    Field.date || Field.arrival || Field.departure || Field.allAboard =>
      value is DateTime,
    Field.visited => value is bool,
    Field.price => value is num && value.isFinite,
    Field.locationType => value is CruiseLocationType,
    Field.mode => value is TransferMode,
    _ => value is String,
  };
  if (!valid) throw ArgumentError('Unexpected field value');
  if (value is DateTime) return value.toIso8601String();
  if (value is Enum) return value.name;
  return value;
}

class _Edit {
  _Edit(this.base, this.draft, this.target, this.now, this.commands) {
    index = draft.cruises.indexWhere((c) => c.id == target.cruise);
    root = index < 0 ? {} : draft.cruises[index].toMap();
  }

  final LocalSnapshot base;
  final LocalDraft draft;
  final Target target;
  final DateTime now;
  final LocalCommands commands;
  late final int index;
  late _Row root;
  bool changed = false;

  void history(_Row excursion, _Row details) => draft.editHistory.add({
    'id': const Uuid().v4(), 'cruise': target.cruise,
    'excursion': excursion['id'], 'atUtc': now.toIso8601String(), ...details,
  });

  void work(String resource, String operation, {bool cruise = false,
      String? hash, DateTime? due}) {
    final pending = cruise ? draft.cruisePending : draft.documentPending;
    if (pending.any((r) => r['revision'] == base.revision + 1 &&
        r['resource'] == resource && r['operation'] == operation)) {
      return;
    }
    pending.add({
      'id': const Uuid().v4(), 'remote': null, 'epoch': null,
      'resource': resource, 'revision': base.revision + 1,
      'operation': operation, 'attempt': 0, 'nextUtc': due?.toIso8601String(),
      'failure': null, 'uncertain': false, 'expectedHash': hash,
    });
    changed = true;
  }

  void save(_Row row) {
    if (row['id'] == null || root['id'] != target.cruise) {
      throw StateError('Missing target');
    }
    void range(_Row data, String start, String end) {
      if (data[start] != null && data[end] != null &&
          DateTime.parse(data[end]).isBefore(DateTime.parse(data[start]))) {
        throw ArgumentError('Invalid date range');
      }
    }
    if (row['period'] != null) range(row['period'], 'start', 'end');
    range(row, 'start', 'end');
    range(row, 'arrival', 'departure');
    final last = DateTime.tryParse(row['updatedAtUtc'] ?? '');
    row['updatedAtUtc'] = last != null && !now.isAfter(last)
        ? last.add(const Duration(microseconds: 1)).toIso8601String()
        : now.toIso8601String();
    if (row['deletedAtUtc'] != null) row['deletedAtUtc'] = row['updatedAtUtc'];
    final next = Cruise.fromMap(root);
    if (!_same(next.toMap(), root)) throw ArgumentError('Lossy edit');
    if (index < 0) {
      draft.cruises.add(next);
    } else {
      draft.cruises[index] = next;
    }
    work(target.cruise, 'publishCruise', cruise: true);
  }
}
