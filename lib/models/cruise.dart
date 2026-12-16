import 'field_change.dart';
import 'cruise_location.dart';
import 'identifiable.dart';
import 'period.dart';
import 'ship.dart';
import 'documents/document_ids.dart';
import 'excursion.dart';
import 'sync_metadata.dart';
import 'travel/base_travel.dart';
import 'travel/factory.dart';
import 'route/route_item.dart';
import 'route/factory.dart' as rf;

class Cruise extends Identifiable {
  static const Object _unset = Object();

  @override
  final String id;
  final String title;
  final Ship ship;
  final Period period;
  final String? cabinNumber;
  final String? deckNumber;
  final String? deckname;
  final List<Excursion> excursions;
  final List<TravelItem> travel;
  final List<RouteItem> route;
  final List<CruiseLocation> locations;
  final List<String> documentIds;
  final DateTime? updatedAtUtc;
  final DateTime? deletedAtUtc;

  Cruise({
    required this.id,
    required this.title,
    required this.ship,
    required this.period,
    this.cabinNumber,
    this.deckNumber,
    this.deckname,
    this.excursions = const [],
    this.travel = const [],
    this.route = const [],
    this.locations = const [],
    List<String> documentIds = const [],
    this.updatedAtUtc,
    this.deletedAtUtc,
  }) : documentIds = DocumentIds.fromJsonValue(documentIds);

  Cruise copyWith({
    String? id,
    String? title,
    Ship? ship,
    Period? period,
    String? cabinNumber,
    String? deckNumber,
    String? deckname,
    List<Excursion>? excursions,
    List<TravelItem>? travel,
    List<RouteItem>? route,
    List<CruiseLocation>? locations,
    List<String>? documentIds,
    Object? updatedAtUtc = _unset,
    Object? deletedAtUtc = _unset,
    FieldChange<String> cabinNumberChange = const FieldChange.unchanged(),
    FieldChange<String> deckNumberChange = const FieldChange.unchanged(),
    FieldChange<String> decknameChange = const FieldChange.unchanged(),
  }) =>
      Cruise(
        id: id ?? this.id,
        title: title ?? this.title,
        ship: ship ?? this.ship,
        period: period ?? this.period,
        cabinNumber: cabinNumberChange.applyTo(this.cabinNumber, legacy: cabinNumber),
        deckNumber: deckNumberChange.applyTo(this.deckNumber, legacy: deckNumber),
        deckname: decknameChange.applyTo(this.deckname, legacy: deckname),
        excursions: excursions ?? this.excursions,
        travel: travel ?? this.travel,
        route: route ?? this.route,
        locations: locations ?? this.locations,
        documentIds: documentIds ?? this.documentIds,
        updatedAtUtc: identical(updatedAtUtc, _unset)
            ? this.updatedAtUtc
            : updatedAtUtc as DateTime?,
        deletedAtUtc: identical(deletedAtUtc, _unset)
            ? this.deletedAtUtc
            : deletedAtUtc as DateTime?,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'ship': ship.toMap(),
        'period': period.toMap(),
        'cabinNumber': cabinNumber,
        'deckNumber': deckNumber,
        'deckname': deckname,
        'excursions': excursions.map((e) => e.toMap()).toList(),
        'travel': travel.map((t) => t.toMap()).toList(),
        'route': route.map((r) => r.toMap()).toList(),
        'locations': locations.map((l) => l.toMap()).toList(),
        'documentIds': documentIds,
        'updatedAtUtc': writeNullableUtcDateTime(updatedAtUtc),
        'deletedAtUtc': writeNullableUtcDateTime(deletedAtUtc),
      };

  factory Cruise.fromMap(Map<String, dynamic> map) => Cruise(
        id: map['id'],
        title: map['title'],
        ship: Ship.fromMap(Map<String, dynamic>.from(map['ship'])),
        period: Period.fromMap(Map<String, dynamic>.from(map['period'])),
        cabinNumber: map['cabinNumber'],
        deckNumber: map['deckNumber'],
        deckname: map['deckname'],
        excursions: (map['excursions'] as List? ?? const [])
            .map((e) => Excursion.fromMap(Map<String, dynamic>.from(e)))
            .toList(growable: false),
        travel: (map['travel'] as List? ?? const [])
            .map((e) => travelItemFromMap(Map<String, dynamic>.from(e)))
            .toList(growable: false),
        route: (map['route'] as List? ?? const [])
            .map((e) => rf.routeItemFromMap(Map<String, dynamic>.from(e)))
            .toList(growable: false),
        locations: (map['locations'] as List? ?? const [])
            .map((e) => CruiseLocation.fromMap(Map<String, dynamic>.from(e)))
            .toList(growable: false),
        documentIds: DocumentIds.fromJsonValue(map['documentIds']),
        updatedAtUtc: readNullableUtcDateTime(map, 'updatedAtUtc'),
        deletedAtUtc: readNullableUtcDateTime(map, 'deletedAtUtc'),
      );

  CruiseLocation? locationById(String? id) {
    for (final location in locations) {
      if (location.id == id) return location;
    }
    return null;
  }

  String locationName(String? id) => locationById(id)?.name ?? '';

  @override
  List<Object?> get props => [
        id,
        title,
        ship,
        period,
        cabinNumber,
        deckNumber,
        deckname,
        excursions,
        travel,
        route,
        locations,
        documentIds,
        updatedAtUtc,
        deletedAtUtc,
      ];
}
