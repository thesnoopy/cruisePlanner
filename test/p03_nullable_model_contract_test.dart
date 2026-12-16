import 'dart:convert';

import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/cruise_location.dart';
import 'package:cruiseplanner/models/excursion.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_mode.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_part.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_plan.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_trigger.dart';
import 'package:cruiseplanner/models/excursions/excursion_stop.dart';
import 'package:cruiseplanner/models/field_change.dart';
import 'package:cruiseplanner/models/period.dart';
import 'package:cruiseplanner/models/route/port_call_item.dart';
import 'package:cruiseplanner/models/route/sea_day_item.dart';
import 'package:cruiseplanner/models/ship.dart';
import 'package:cruiseplanner/models/travel/base_travel.dart';
import 'package:cruiseplanner/models/travel/cruise_check_in_item.dart';
import 'package:cruiseplanner/models/travel/cruise_check_out_item.dart';
import 'package:cruiseplanner/models/travel/factory.dart';
import 'package:cruiseplanner/models/travel/flight_item.dart';
import 'package:cruiseplanner/models/travel/hotel_item.dart';
import 'package:cruiseplanner/models/travel/rental_car_item.dart';
import 'package:cruiseplanner/models/travel/train_item.dart';
import 'package:cruiseplanner/models/travel/transfer_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final day = DateTime.utc(2026, 6, 1);
  final updated = DateTime.utc(2026, 5, 1);
  const links = ['doc-1', 'doc-2'];
  const ship = Ship(name: 'Test ship', operatorName: 'First operator');
  final location = CruiseLocation(
    id: 'port',
    name: 'Test port',
    type: CruiseLocationType.port,
    updatedAtUtc: updated,
  );
  const stop = ExcursionStop(
    id: 'stop',
    name: 'Test stop',
    address: 'Test address',
    visited: true,
  );
  final excursion = Excursion(
    id: 'excursion',
    title: 'Test excursion',
    date: day,
    locationId: location.id,
    meetingPoint: 'Gate A',
    notes: 'Bring water',
    price: 25,
    currency: 'EUR',
    stops: const [stop],
    documentIds: links,
    updatedAtUtc: updated,
    paymentPlan: const ExcursionPaymentPlan(
      mode: ExcursionPaymentMode.fullOnBooking,
      parts: [
        ExcursionPaymentPart(
          trigger: ExcursionPaymentTrigger.onBooking,
          amount: 25,
        ),
      ],
    ),
  );
  final port = PortCallItem(
    id: 'visit',
    date: day,
    locationId: location.id,
    arrival: DateTime.utc(2026, 6, 1, 8),
    departure: DateTime.utc(2026, 6, 1, 18),
    allAboard: DateTime.utc(2026, 6, 1, 17),
    notes: 'Pier A',
    documentIds: links,
    updatedAtUtc: updated,
  );
  final sea = SeaDayItem(
    id: 'sea',
    date: DateTime.utc(2026, 6, 2),
    notes: 'Deck tour',
    documentIds: links,
    updatedAtUtc: updated,
  );
  final cruise = Cruise(
    id: 'cruise',
    title: 'Test cruise',
    ship: ship,
    period: Period(start: day, end: sea.date),
    cabinNumber: '801',
    deckNumber: '8',
    deckname: 'Sun',
    locations: [location],
    excursions: [excursion],
    route: [port, sea.copyWith(deletedAtUtc: updated)],
    documentIds: links,
    updatedAtUtc: updated,
  );

  // Use the same typed arguments as the editors while retaining legacy controls.
  final root = _FieldChecks<Cruise>(
    cruise,
    cruise.copyWith,
    (c) => c.toMap(),
    Cruise.fromMap,
  );
  root.field('cabinNumber', '802', (c) => c.cabinNumber,
      (v) => cruise.copyWith(cabinNumber: v),
      (v) => cruise.copyWith(cabinNumberChange: v));
  root.field('deckNumber', '9', (c) => c.deckNumber,
      (v) => cruise.copyWith(deckNumber: v),
      (v) => cruise.copyWith(deckNumberChange: v));
  root.field('deckname', 'Sky', (c) => c.deckname,
      (v) => cruise.copyWith(deckname: v),
      (v) => cruise.copyWith(decknameChange: v));
  final vessel = _FieldChecks<Ship>(
    ship,
    ship.copyWith,
    (s) => s.toMap(),
    Ship.fromMap,
  );
  vessel.field('operatorName', 'Second operator', (s) => s.operatorName,
      (v) => ship.copyWith(operatorName: v),
      (v) => ship.copyWith(operatorNameChange: v));

  // Isolate each ExcursionEditScreen input from payment plan rebuilding.
  final tour = _FieldChecks<Excursion>(
    excursion,
    excursion.copyWith,
    (e) => e.toMap(),
    Excursion.fromMap,
  );
  tour.field('meetingPoint', 'Gate B', (e) => e.meetingPoint,
      (v) => excursion.copyWith(meetingPoint: v),
      (v) => excursion.copyWith(meetingPointChange: v));
  tour.field('notes', 'Bring a hat', (e) => e.notes,
      (v) => excursion.copyWith(notes: v),
      (v) => excursion.copyWith(notesChange: v));
  tour.field<num>('price', 0, (e) => e.price,
      (v) => excursion.copyWith(price: v),
      (v) => excursion.copyWith(priceChange: v));
  tour.field('currency', 'USD', (e) => e.currency,
      (v) => excursion.copyWith(currency: v),
      (v) => excursion.copyWith(currencyChange: v));

  // RouteEditScreen has a clearable notes input for both route types.
  final visit = _FieldChecks<PortCallItem>(
    port,
    port.copyWith,
    (p) => p.toMap(),
    PortCallItem.fromMap,
  );
  visit.field('notes', 'Pier B', (p) => p.notes,
      (v) => port.copyWith(notes: v),
      (v) => port.copyWith(notesChange: v));
  final seaDay = _FieldChecks<SeaDayItem>(
    sea,
    sea.copyWith,
    (s) => s.toMap(),
    SeaDayItem.fromMap,
  );
  seaDay.field('notes', 'Pool', (s) => s.notes, (v) => sea.copyWith(notes: v),
      (v) => sea.copyWith(notesChange: v));

  final travel = <String, dynamic>{
    'start': day.toIso8601String(),
    'end': sea.date.toIso8601String(),
    'from': 'Origin',
    'to': 'Destination',
    'notes': 'Travel notes',
    'price': 45,
    'currency': 'EUR',
    'recordLocator': 'REF1',
    'documentIds': links,
    'updatedAtUtc': updated.toIso8601String(),
  };
  final flight = FlightItem.fromMap({
    ...travel,
    'id': 'flight',
    'carrier': 'Air A',
    'flightNo': 'AA1',
  });
  final train = TrainItem.fromMap({...travel, 'id': 'train'});
  final transfer = TransferItem.fromMap({
    ...travel,
    'id': 'transfer',
    'mode': 'taxi',
  });
  final car = RentalCarItem.fromMap({
    ...travel,
    'id': 'car',
    'company': 'Car A',
  });
  final hotel = HotelItem.fromMap({
    ...travel,
    'id': 'hotel',
    'name': 'Test hotel',
    'company': 'Hotel group',
    'location': 'Town A',
    'address': 'Test street',
  });
  final checkIn = CruiseCheckIn.fromMap({...travel, 'id': 'in'});
  final checkOut = CruiseCheckOut.fromMap({...travel, 'id': 'out'});
  _travelFields(
    flight,
    flight.copyWith,
    locator: (v) => flight.copyWith(recordLocatorChange: v),
  );
  _travelFields(train, train.copyWith);
  _travelFields(transfer, transfer.copyWith);
  _travelFields(
    car,
    car.copyWith,
    locator: (v) => car.copyWith(recordLocatorChange: v),
  );
  _travelFields(
    hotel,
    hotel.copyWith,
    locator: (v) => hotel.copyWith(recordLocatorChange: v),
  );
  _travelNotes(checkIn, checkIn.copyWith);
  _travelNotes(checkOut, checkOut.copyWith);

  group('FieldChange contract', () {
    test('unchanged uses the current value and clear is idempotent', () {
      const keep = FieldChange<String>.unchanged();
      const clear = FieldChange<String>.clear();
      expect(keep.applyTo(null), isNull);
      expect(keep.applyTo('latest'), 'latest');
      expect(clear.applyTo('latest'), isNull);
      expect(clear.applyTo(null), isNull);
    });

    test('set accepts zero and a narrower type on a decimal price', () {
      const zero = FieldChange<int>.set(0);
      expect(zero.isClear, isFalse);
      expect(zero.applyTo(null), 0);
      final priced = flight.copyWith(price: 12.5);
      expect(priced.copyWith(priceChange: zero).price, 0);
    });

    test('rejects conflicting legacy and typed writes', () {
      expect(
        () => cruise.copyWith(
          deckname: 'Old API',
          decknameChange: const FieldChange.clear(),
        ),
        throwsArgumentError,
      );
    });

    test('unchanged input preserves a newer value and whitespace clears', () {
      expect(FieldChange.text('A', ' A ').applyTo('B'), 'B');
      expect(FieldChange.text('A', '  ').applyTo('A'), isNull);
      expect(FieldChange.text(null, ' B ').applyTo(null), 'B');
    });

    test('numbers distinguish rounding, zero, clear and invalid input', () {
      FieldChange<num>? edit(String text) => FieldChange.tryNumber(
        original: 1.23456,
        initialText: '1.235',
        draft: text,
        parse: num.tryParse,
      );
      expect(edit('1.235')!.applyTo(1.23456), 1.23456);
      expect(edit('0')!.applyTo(1.23456), 0);
      expect(edit('')!.isClear, isTrue);
      expect(edit('invalid'), isNull);
      expect(edit('NaN'), isNull);
      expect(edit('Infinity'), isNull);
    });
  });

  group('Existing behavior', () {
    test('hotel save retains the hidden company and required name on null', () {
      final saved = hotel.copyWith(company: null, name: null);
      expect(saved.company, 'Hotel group');
      expect(saved.name, 'Test hotel');
      expect(saved.toMap(), hotel.toMap());
    });

    test('stop visit updates retain the address, rebuilding can clear it', () {
      expect(stop.copyWith(visited: false).address, stop.address);
      final rebuilt = ExcursionStop(
        id: stop.id,
        name: stop.name,
        address: null,
        visited: stop.visited,
      );
      expect(rebuilt.toMap(), {...stop.toMap(), 'address': null});
      expect(rebuilt, isNot(equals(stop)));
      expect(ExcursionStop.fromMap(rebuilt.toMap()), rebuilt);
    });

    test('excursion location distinguishes omission, replacement and null', () {
      expect(excursion.copyWith().locationId, location.id);
      expect(excursion.copyWith(locationId: 'other').locationId, 'other');
      final cleared = excursion.copyWith(locationId: null);
      expect(cleared.locationId, isNull);
      expect(cleared.toMap(), {...excursion.toMap(), 'locationId': null});
      expect(cleared, isNot(equals(excursion)));
      expect(Excursion.fromMap(cleared.toMap()), cleared);
    });

    test('location sync timestamps distinguish omission and explicit null', () {
      final deleted = location.copyWith(deletedAtUtc: updated);
      expect(deleted, isNot(equals(location)));
      expect(deleted.copyWith(), deleted);
      expect(CruiseLocation.fromMap(deleted.toMap()), deleted);
      expect(deleted.copyWith(deletedAtUtc: null), location);
      final unstamped = deleted.copyWith(updatedAtUtc: null);
      expect(unstamped.toMap(), {...deleted.toMap(), 'updatedAtUtc': null});
      expect(unstamped, isNot(equals(deleted)));
    });
  });
}

// Use the concrete copyWith tear-offs. TravelItem itself has no copyWith.
_FieldChecks<TravelItem> _travelNotes(
  TravelItem item,
  TravelItem Function({String? notes, FieldChange<String> notesChange}) copy,
) {
  final model = _FieldChecks<TravelItem>(
    item,
    copy,
    (t) => t.toMap(),
    travelItemFromMap,
  );
  model.field('notes', 'New notes', (t) => t.notes, (v) => copy(notes: v),
      (v) => copy(notesChange: v));
  return model;
}

void _travelFields(
  TravelItem item,
  TravelItem Function({
    String? notes,
    num? price,
    String? currency,
    String? recordLocator,
    FieldChange<String> notesChange,
    FieldChange<num> priceChange,
    FieldChange<String> currencyChange,
  }) copy, {
  TravelItem Function(FieldChange<String>)? locator,
}) {
  final model = _travelNotes(item, copy);
  model.field<num>('price', 0, (t) => t.price, (v) => copy(price: v),
      (v) => copy(priceChange: v));
  model.field('currency', 'USD', (t) => t.currency, (v) => copy(currency: v),
      (v) => copy(currencyChange: v));
  if (locator != null) {
    model.field('recordLocator', 'REF2', (t) => t.recordLocator,
        (v) => copy(recordLocator: v), locator);
  }
  if (item is FlightItem) {
    model.field('carrier', 'Air B', (t) => (t as FlightItem).carrier,
        (v) => item.copyWith(carrier: v),
        (v) => item.copyWith(carrierChange: v));
    model.field('flightNo', 'BB2', (t) => (t as FlightItem).flightNo,
        (v) => item.copyWith(flightNo: v),
        (v) => item.copyWith(flightNoChange: v));
  } else if (item is RentalCarItem) {
    model.field('company', 'Car B', (t) => (t as RentalCarItem).company,
        (v) => item.copyWith(company: v),
        (v) => item.copyWith(companyChange: v));
  } else if (item is HotelItem) {
    model.field('location', 'Town B', (t) => (t as HotelItem).location,
        (v) => item.copyWith(location: v),
        (v) => item.copyWith(locationChange: v));
  }
}

class _FieldChecks<T extends Object> {
  _FieldChecks(this.original, this.copy, this.encode, this.decode);

  final T original;
  final T Function() copy;
  final Map<String, dynamic> Function(T) encode;
  final T Function(Map<String, dynamic>) decode;

  void field<V extends Object>(
    String key,
    V replacement,
    V? Function(T) read,
    T Function(V?) write,
    T Function(FieldChange<V>) change,
  ) {
    final label = '${original.runtimeType}.$key';

    void check(T result, V? value, Map<String, dynamic> before) {
      final expected = {...before, key: value};
      expect(read(result), value, reason: label);
      final encoded = encode(result);
      expect(encoded, expected);
      expect(result, isNot(equals(original)));
      final json = jsonDecode(jsonEncode(encoded)) as Map<String, dynamic>;
      final restored = decode(json);
      expect(read(restored), value);
      expect(restored, equals(result));
      expect(encode(restored), expected);
      expect(encode(original), before);
    }

    test('$label retains omitted values, accepts a value and decodes null', () {
      final before = encode(original);
      expect(read(original), isNotNull);
      expect(before, containsPair(key, read(original)));
      final unchanged = copy();
      expect(read(unchanged), read(original));
      expect(unchanged, equals(original));
      expect(encode(unchanged), before);
      check(write(replacement), replacement, before);
      expect(encode(write(null)), before);
      expect(encode(change(FieldChange<V>.unchanged())), before);
      check(change(FieldChange<V>.set(replacement)), replacement, before);
      check(decode({...before, key: null}), null, before);
    });

    // The Stage A call passed null here. Only the mutation entry point changes.
    test('$label clears an emptied editor input', () {
      final before = encode(original);
      expect(read(original), isNotNull);
      check(change(FieldChange<V>.clear()), null, before);
    });
  }
}
