
import '../field_change.dart';
import 'base_travel.dart';

class HotelItem extends TravelItem {
  static const Object _unset = Object();

  @override
  final String id;
  @override
  final DateTime start;
  @override
  final DateTime? end;
  @override
  final String? from;
  @override
  final String? to;
  @override
  final String? notes;
  @override
  final num? price;
  @override
  final String? currency;
  @override
  final String? recordLocator;
  @override
  final List<String> documentIds;
  @override
  final DateTime? updatedAtUtc;
  @override
  final DateTime? deletedAtUtc;

  final String? company;
  final String name;
  final String? location;

  /// Free-form postal address (e.g. "Musterstraße 1, 40210 Düsseldorf, Deutschland").
  ///
  /// Most taxi/navigation apps accept either a plain-text query/address or
  /// coordinates. We start with a human-readable address and can extend the
  /// model later with optional latitude/longitude if you want deterministic
  /// routing and fewer ambiguities.
  final String? address;

  HotelItem({
    required this.id,
    required this.start,
    this.end,
    this.from,
    this.to,
    this.notes,
    this.price,
    this.currency,
    this.company,
    required this.name,
    this.location,
    this.address,
    this.recordLocator,
    List<String> documentIds = const [],
    this.updatedAtUtc,
    this.deletedAtUtc,
  }) : documentIds = TravelItem.readDocumentIds(documentIds);

  @override
  TravelKind get kind => TravelKind.hotel;

  HotelItem copyWith({
    String? id,
    DateTime? start,
    DateTime? end,
    String? from,
    String? to,
    String? notes,
    num? price,
    String? currency,
    String? company,
    String? name,
    String? location,
    String? address,
    String? recordLocator,
    List<String>? documentIds,
    Object? updatedAtUtc = _unset,
    Object? deletedAtUtc = _unset,
    FieldChange<String> notesChange = const FieldChange.unchanged(),
    FieldChange<num> priceChange = const FieldChange.unchanged(),
    FieldChange<String> currencyChange = const FieldChange.unchanged(),
    FieldChange<String> locationChange = const FieldChange.unchanged(),
    FieldChange<String> recordLocatorChange = const FieldChange.unchanged(),
  }) =>
      HotelItem(
        id: id ?? this.id,
        start: start ?? this.start,
        end: end ?? this.end,
        from: from ?? this.from,
        to: to ?? this.to,
        notes: notesChange.applyTo(this.notes, legacy: notes),
        price: priceChange.applyTo(this.price, legacy: price),
        currency: currencyChange.applyTo(this.currency, legacy: currency),
        company: company ?? this.company,
        name: name ?? this.name,
        location: locationChange.applyTo(this.location, legacy: location),
        address: address ?? this.address,
        recordLocator: recordLocatorChange.applyTo(this.recordLocator, legacy: recordLocator),
        documentIds: documentIds ?? this.documentIds,
        updatedAtUtc: identical(updatedAtUtc, _unset)
            ? this.updatedAtUtc
            : updatedAtUtc as DateTime?,
        deletedAtUtc: identical(deletedAtUtc, _unset)
            ? this.deletedAtUtc
            : deletedAtUtc as DateTime?,
      );

  @override
  Map<String, dynamic> toMap() => {
        'type': 'hotel',
        'id': id,
        'start': start.toIso8601String(),
        'end': end?.toIso8601String(),
        'from': from,
        'to': to,
        'notes': notes,
        'price': price,
        'currency': currency,
        'company': company,
        'name': name,
        'location': location,
        'address': address,
        'recordLocator': recordLocator,
        'documentIds': documentIds,
        'updatedAtUtc': TravelItem.writeSyncTimestamp(updatedAtUtc),
        'deletedAtUtc': TravelItem.writeSyncTimestamp(deletedAtUtc),
      };

  factory HotelItem.fromMap(Map<String, dynamic> map) => HotelItem(
        id: map['id'],
        start: DateTime.parse(map['start']),
        end: map['end'] != null ? DateTime.parse(map['end']) : null,
        from: map['from'],
        to: map['to'],
        notes: map['notes'],
        price: map['price'],
        currency: map['currency'],
        company: map['company'],
        name: map['name'],
        location: map['location'],
        address: map['address'],
        recordLocator: map['recordLocator'],
        documentIds: TravelItem.readDocumentIds(map['documentIds']),
        updatedAtUtc: TravelItem.readSyncTimestamp(map, 'updatedAtUtc'),
        deletedAtUtc: TravelItem.readSyncTimestamp(map, 'deletedAtUtc'),
      );

  @override
  List<Object?> get props => [id, kind, start, end, from, to, notes, price, currency, company, name, location, address, recordLocator, documentIds, updatedAtUtc, deletedAtUtc];
}
