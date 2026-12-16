import 'dart:convert';

import 'package:cruiseplanner/l10n/app_localizations.dart';
import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/cruise_location.dart';
import 'package:cruiseplanner/models/excursion.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_mode.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_part.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_plan.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_trigger.dart';
import 'package:cruiseplanner/models/period.dart';
import 'package:cruiseplanner/models/route/port_call_item.dart';
import 'package:cruiseplanner/models/route/sea_day_item.dart';
import 'package:cruiseplanner/models/ship.dart';
import 'package:cruiseplanner/models/travel/hotel_item.dart';
import 'package:cruiseplanner/screens/details/cruise_edit_screen.dart';
import 'package:cruiseplanner/screens/excursions/excursion_edit_screen.dart';
import 'package:cruiseplanner/screens/route/route_edit_screen.dart';
import 'package:cruiseplanner/screens/travel/travel_edit_screen.dart';
import 'package:cruiseplanner/sync/cruise_persistence_migration.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'cruises_json_v3';
const _hotelEditor = TravelEditScreen(travelItemId: 'hotel');
const _excursionEditor = ExcursionEditScreen(excursionId: 'tour');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime.utc(2026, 6, 1);
  final paidOn = DateTime.utc(2026, 5, 1);
  final cruise = Cruise(
    id: 'cruise',
    title: 'Test cruise',
    ship: const Ship(name: 'Test ship', operatorName: 'Operator'),
    period: Period(start: day, end: DateTime.utc(2026, 6, 8)),
    cabinNumber: '801',
    deckNumber: '8',
    deckname: 'Sun',
    locations: [
      CruiseLocation(id: 'port', name: 'Port', type: CruiseLocationType.port),
    ],
    route: [
      PortCallItem(id: 'visit', date: day, locationId: 'port', notes: 'Pier'),
      SeaDayItem(id: 'hidden', date: day, deletedAtUtc: paidOn),
    ],
    travel: [
      HotelItem(
        id: 'hotel',
        start: day,
        name: 'Test hotel',
        company: 'Hidden company',
        address: 'Hidden address',
        location: 'Town',
        notes: 'Old notes',
        recordLocator: 'REF',
        price: 12.34567,
        currency: 'EUR',
      ),
    ],
    excursions: [
      Excursion(
        id: 'tour',
        title: 'Test tour',
        date: day,
        locationId: 'port',
        meetingPoint: 'Gate',
        notes: 'Old notes',
        price: 25,
        currency: 'EUR',
        paymentPlan: ExcursionPaymentPlan(
          mode: ExcursionPaymentMode.fullOnBooking,
          parts: [
            ExcursionPaymentPart(
              trigger: ExcursionPaymentTrigger.onBooking,
              amount: 25,
              isPaid: true,
              paidOn: paidOn,
            ),
          ],
        ),
      ),
    ],
  );

  setUp(() {
    // The existing store schedules sync after save. No remote is configured.
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SharedPreferences.setMockInitialValues({
      _key: jsonEncode(cruiseStoragePayload([cruise])),
    });
  });

  testWidgets('root clears ship and cabin fields and retains hidden children',
      (tester) async {
    await _open(tester, const CruiseEditScreen(cruiseId: 'cruise'));
    await tester.enterText(_field('Company'), '');
    await tester.enterText(_field('Cabin Number'), '');
    await tester.enterText(_field('Deck Number'), '9');
    await tester.enterText(_field('Deck name'), '  ');
    final saved = await _save(tester);
    expect(saved.ship.operatorName, isNull);
    expect(saved.cabinNumber, isNull);
    expect(saved.deckNumber, '9');
    expect(saved.deckname, isNull);
    expect(saved.route, cruise.route);
    expect(saved.excursions, cruise.excursions);
    expect(saved.travel, cruise.travel);
  });

  testWidgets('port clears notes and keeps the required location', (tester) async {
    await _open(tester, const RouteEditScreen(
      cruiseId: 'cruise',
      routeItemId: 'visit',
    ));
    await tester.enterText(_field('Notes (optional)'), '');
    final visit = (await _save(tester)).route.first as PortCallItem;
    expect(visit.notes, isNull);
    expect(visit.locationId, 'port');
  });

  testWidgets('hotel clears visible fields and keeps hidden and newer values',
      (tester) async {
    await _open(tester, _hotelEditor);
    await tester.enterText(_field('Notes (optional)'), '');
    await tester.enterText(_field('Booking number (optional)'), '');
    await tester.enterText(_field('Address'), '');
    final hotel = cruise.travel.single as HotelItem;
    final latest = cruise.copyWith(travel: [hotel.copyWith(currency: 'USD')]);
    await _persist(latest);
    final saved = (await _save(tester)).travel.single as HotelItem;
    expect(saved.notes, isNull);
    expect(saved.recordLocator, isNull);
    expect(saved.location, isNull);
    expect(saved.company, hotel.company);
    expect(saved.address, hotel.address);
    expect(saved.currency, 'USD');
    expect(saved.price, hotel.price);
  });

  for (final input in ['', '0']) {
    testWidgets('hotel price input "$input" distinguishes clearing from zero',
        (tester) async {
      await _open(tester, _hotelEditor);
      await tester.enterText(_field('Price'), input);
      await tester.enterText(_field('Currency (optional)'), '');
      final saved = (await _save(tester)).travel.single;
      expect(saved.price, input.isEmpty ? null : 0);
      expect(saved.currency, isNull);
    });
  }

  for (final editor in [_hotelEditor, _excursionEditor]) {
    testWidgets('${editor.runtimeType} rejects invalid prices without a write',
        (tester) async {
      await _open(tester, editor);
      await tester.enterText(_field('Price'), 'invalid');
      await _reject(tester, editor, cruise);
    });
  }

  testWidgets('clearing excursion text preserves recorded payment details',
      (tester) async {
    await _open(tester, _excursionEditor);
    await tester.enterText(_field('Meeting Point'), '');
    await tester.enterText(_field('Notes (optional)'), '');
    final saved = (await _save(tester)).excursions.single;
    expect(saved.meetingPoint, isNull);
    expect(saved.notes, isNull);
    expect(saved.price, 25);
    expect(saved.currency, 'EUR');
    expect(saved.paymentPlan, cruise.excursions.single.paymentPlan);
    expect(saved.paymentPlan!.parts.single.paidOn, paidOn);
  });

  for (final entry in {
    'Price': '',
    'Currency (optional)': 'USD',
  }.entries) {
    testWidgets('protects recorded payments when editing ${entry.key}',
        (tester) async {
      await _open(tester, _excursionEditor);
      await tester.enterText(_field(entry.key), entry.value);
      await _reject(tester, _excursionEditor, cruise);
    });
  }

  testWidgets('a changed total cannot rewrite a recorded payment', (tester) async {
    await _open(tester, _excursionEditor);
    await tester.enterText(_field('Price'), '50');
    await _reject(tester, _excursionEditor, cruise);
  });

  final withoutPlan = cruise.copyWith(excursions: [
    Excursion.fromMap({
      ...cruise.excursions.single.toMap(),
      'paymentPlan': null,
    }),
  ]);
  testWidgets('price and currency can be cleared without creating a plan',
      (tester) async {
    await _persist(withoutPlan);
    await _open(tester, _excursionEditor);
    await tester.enterText(_field('Price'), '');
    await tester.enterText(_field('Currency (optional)'), '');
    final saved = (await _save(tester)).excursions.single;
    expect(saved.price, isNull);
    expect(saved.currency, isNull);
    expect(saved.paymentPlan, isNull);
  });

  testWidgets('a price edit cannot replace a payment recorded after loading',
      (tester) async {
    await _persist(withoutPlan);
    await _open(tester, _excursionEditor);
    await tester.enterText(_field('Price'), '50');
    await _persist(cruise);
    await _reject(tester, _excursionEditor, cruise);
  });

  testWidgets('a new remaining payment preserves the original paid deposit',
      (tester) async {
    final deposit = ExcursionPaymentPart(
      trigger: ExcursionPaymentTrigger.onBooking,
      amount: 10,
      isPaid: true,
      paidOn: paidOn,
    );
    final split = cruise.excursions.single.copyWith(
      paymentPlan: ExcursionPaymentPlan(
        mode: ExcursionPaymentMode.depositAndRestDate,
        parts: [
          deposit,
          const ExcursionPaymentPart(
            trigger: ExcursionPaymentTrigger.beforeDate,
            amount: 15,
          ),
        ],
      ),
    );
    final initial = cruise.copyWith(excursions: [split]);
    await _persist(initial);
    await _open(tester, _excursionEditor);
    await tester.enterText(_field('Deposit'), 'invalid');
    await _reject(tester, _excursionEditor, initial);
    await tester.enterText(_field('Deposit'), '11');
    await _reject(tester, _excursionEditor, initial);
    await tester.enterText(_field('Deposit'), '10');
    await tester.tap(find.byType(CheckboxListTile).last);
    await tester.pumpAndSettle();
    final saved = (await _save(tester)).excursions.single;
    expect(saved.paymentPlan!.parts.first, deposit);
    expect(saved.paymentPlan!.parts.last.isPaid, isTrue);
    expect(saved.paymentPlan!.parts.last.amount, 15);
  });
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _open(WidgetTester tester, Widget editor) async {
  await tester.binding.setSurfaceSize(const Size(900, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: const Scaffold(body: Text('Home')),
  ));
  await tester.pumpAndSettle();
  final navigator = tester.state<NavigatorState>(find.byType(Navigator));
  navigator.push<void>(MaterialPageRoute<void>(builder: (_) => editor));
  await tester.pumpAndSettle();
  expect(find.text('Save'), findsOneWidget);
}

Future<void> _persist(Cruise cruise) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_key, jsonEncode(cruiseStoragePayload([cruise])));
}

Future<Cruise> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
  expect(find.text('Home'), findsOneWidget);
  await tester.pump(const Duration(seconds: 1));
  final prefs = await SharedPreferences.getInstance();
  return decodeCruisePersistenceData(jsonDecode(prefs.getString(_key)!))
      .cruises.single;
}

Future<void> _reject(WidgetTester tester, Widget editor, Cruise before) async {
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
  expect(find.byType(editor.runtimeType), findsOneWidget);
  final prefs = await SharedPreferences.getInstance();
  expect(prefs.getString(_key), jsonEncode(cruiseStoragePayload([before])));
}
