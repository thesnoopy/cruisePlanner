
import 'field_change.dart';
import 'identifiable.dart';
import 'documents/document_ids.dart';
import 'sync_metadata.dart';
import 'excursions/excursion_payment_plan.dart';
import 'excursions/excursion_stop.dart';

class Excursion extends Identifiable {
  static const Object _unset = Object();

  @override
  final String id;
  final String title;
  final DateTime date;
  final String? locationId;
  final String? meetingPoint;
  final String? notes;
  final num? price;
  final String? currency;
  final List<ExcursionStop> stops;
  final List<String> documentIds;
  final DateTime? updatedAtUtc;
  final DateTime? deletedAtUtc;

  final ExcursionPaymentPlan? paymentPlan;

  Excursion({
    required this.id,
    required this.title,
    required this.date,
    this.locationId,
    this.meetingPoint,
    this.notes,
    this.price,
    this.currency,
    this.stops = const [],
    List<String> documentIds = const [],
    this.updatedAtUtc,
    this.deletedAtUtc,
    this.paymentPlan,
  }) : documentIds = DocumentIds.fromJsonValue(documentIds);

  bool get hasRecordedPayments =>
      paymentPlan?.parts.any((part) => part.isPaid || part.paidOn != null) ??
      false;

  bool hasSamePaymentDetails(Excursion other) =>
      price == other.price &&
      currency == other.currency &&
      paymentPlan == other.paymentPlan;

  /// Validate a rebuilt plan before saving. Parts have no stable IDs, so
  /// retain recorded parts in place and reject ambiguous replacements.
  ExcursionPaymentPlan? checkedPaymentPlan(
    ExcursionPaymentPlan draft,
    num total,
  ) {
    if (!total.isFinite || draft.parts.any((p) => !p.amount.isFinite)) {
      return null;
    }
    final sum = draft.parts.fold<double>(0, (a, part) => a + part.amount);
    if (!sum.isFinite || (sum - total).abs() > 1e-9) return null;
    final previous = paymentPlan;
    if (previous == null || !hasRecordedPayments) return draft;
    if (previous.mode != draft.mode ||
        previous.parts.length != draft.parts.length) {
      return null;
    }
    final parts = [...draft.parts];
    for (var i = 0; i < parts.length; i++) {
      final old = previous.parts[i];
      if (!old.isPaid && old.paidOn == null) continue;
      final next = parts[i];
      if (next.trigger != old.trigger ||
          next.amount != old.amount ||
          next.isPaid != old.isPaid ||
          next.dueDate != old.dueDate ||
          next.cashCurrencyPreference != old.cashCurrencyPreference ||
          next.paymentMethods.length != old.paymentMethods.length ||
          !next.paymentMethods.containsAll(old.paymentMethods)) {
        return null;
      }
      parts[i] = old;
    }
    return ExcursionPaymentPlan(mode: draft.mode, parts: parts);
  }

  Excursion copyWith({
    String? id,
    String? title,
    DateTime? date,
    Object? locationId = _unset,
    String? meetingPoint,
    String? notes,
    num? price,
    String? currency,
    List<ExcursionStop>? stops,
    List<String>? documentIds,
    Object? updatedAtUtc = _unset,
    Object? deletedAtUtc = _unset,
    ExcursionPaymentPlan? paymentPlan,
    FieldChange<String> meetingPointChange = const FieldChange.unchanged(),
    FieldChange<String> notesChange = const FieldChange.unchanged(),
    FieldChange<num> priceChange = const FieldChange.unchanged(),
    FieldChange<String> currencyChange = const FieldChange.unchanged(),
  }) {
    return Excursion(
      id: id ?? this.id,
      title: title ?? this.title,
      date: date ?? this.date,
      locationId: identical(locationId, _unset)
          ? this.locationId : locationId as String?,
      meetingPoint: meetingPointChange.applyTo(this.meetingPoint, legacy: meetingPoint),
      notes: notesChange.applyTo(this.notes, legacy: notes),
      price: priceChange.applyTo(this.price, legacy: price),
      currency: currencyChange.applyTo(this.currency, legacy: currency),
      stops: stops ?? this.stops,
      documentIds: documentIds ?? this.documentIds,
      updatedAtUtc: identical(updatedAtUtc, _unset)
          ? this.updatedAtUtc
          : updatedAtUtc as DateTime?,
      deletedAtUtc: identical(deletedAtUtc, _unset)
          ? this.deletedAtUtc
          : deletedAtUtc as DateTime?,
      paymentPlan: paymentPlan ?? this.paymentPlan,
    );
  }

  factory Excursion.fromMap(Map<String, dynamic> map) {
    return Excursion(
      id: map['id'],
      title: map['title'],
      date: DateTime.parse(map['date']),
      locationId: map['locationId'],
      meetingPoint: map['meetingPoint'],
      notes: map['notes'],
      price: map['price'],
      currency: map['currency'],
      stops: (map['stops'] as List? ?? const [])
          .map((e) => ExcursionStop.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList(growable: false),
      documentIds: DocumentIds.fromJsonValue(map['documentIds']),
      updatedAtUtc: readNullableUtcDateTime(map, 'updatedAtUtc'),
      deletedAtUtc: readNullableUtcDateTime(map, 'deletedAtUtc'),
      paymentPlan: map['paymentPlan'] != null
          ? ExcursionPaymentPlan.fromMap(Map<String, dynamic>.from(map['paymentPlan']))
          : null,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'date': date.toIso8601String(),
        'locationId': locationId,
        'meetingPoint': meetingPoint,
        'notes': notes,
        'price': price,
        'currency': currency,
        'stops': stops.map((stop) => stop.toMap()).toList(growable: false),
        'documentIds': documentIds,
        'updatedAtUtc': writeNullableUtcDateTime(updatedAtUtc),
        'deletedAtUtc': writeNullableUtcDateTime(deletedAtUtc),
        'paymentPlan': paymentPlan?.toMap(),
      };

  @override
  List<Object?> get props => [
        id,
        title,
        date,
        locationId,
        meetingPoint,
        notes,
        price,
        currency,
        stops,
        documentIds,
        updatedAtUtc,
        deletedAtUtc,
        paymentPlan,
      ];
}
