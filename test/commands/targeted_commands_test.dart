import 'package:cruiseplanner/commands/local_commands.dart';
import 'package:cruiseplanner/models/cruise_location.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_mode.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_part.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_plan.dart';
import 'package:cruiseplanner/models/excursions/excursion_payment_trigger.dart';
import 'package:cruiseplanner/models/excursions/excursion_stop.dart';
import 'package:cruiseplanner/models/field_change.dart';
import 'package:cruiseplanner/models/travel/factory.dart';
import 'package:cruiseplanner/persistence/local_persistence.dart';
import 'package:flutter_test/flutter_test.dart';

import '../persistence/fixtures.dart';

const root = Target.root('root');
const walk = Target('root', Entity.excursion, 'walk');
const stop = Target('root', Entity.stop, 'stop', excursion: 'walk');

ExcursionPaymentPlan plan({bool paid = false, DateTime? date}) =>
    ExcursionPaymentPlan(mode: ExcursionPaymentMode.fullOnBooking, parts: [
      ExcursionPaymentPart(trigger: ExcursionPaymentTrigger.onBooking,
          amount: 12.345, isPaid: paid, paidOn: date),
    ]);

void main() {
  late Fixture fixture;
  late LocalCommands commands;
  late LocalSnapshot initial;
  setUp(() async {
    fixture = await Fixture.create();
    addTearDown(fixture.dispose);
    final store = fixture.open();
    initial = await store.migrate(source);
    commands = LocalCommands(store, origin: 'device');
  });

  test('concurrent root and nested edits preserve full rows and reject conflicts', () async {
    await Future.wait([
      commands.update(root, initial, const {Field.shipName: FieldChange.set('Ship')}),
      commands.update(root, initial, const {Field.cabinNumber: FieldChange.set('4')}),
      commands.update(stop, initial, const {Field.visited: FieldChange.set(false)}),
      commands.update(walk, initial, const {Field.notes: FieldChange.set('Notes')}),
    ]);
    final saved = await fixture.open().read();
    final cruise = saved.cruises.single;
    expect(cruise.route.last.deletedAtUtc, DateTime.parse(timestamp));
    expect(cruise.ship.name, 'Ship');
    expect(cruise.cabinNumber, '4');
    expect(cruise.excursions.single.notes, 'Notes');
    expect(cruise.excursions.single.stops.single.visited, isFalse);
    expect(saved.cruiseState['pending'].length, initial.cruiseState['pending'].length + 4);
    expect((await commands.update(root, initial, const {
      Field.shipName: FieldChange.set('Ship'),
    })).commitId, saved.commitId);
    await expectLater(commands.update(root, initial, const {
      Field.shipName: FieldChange.set('Other'),
    }), throwsStateError);
    await expectLater(commands.update(root, saved, {
      Field.periodEnd: FieldChange.set(DateTime.utc(2000)),
    }), throwsArgumentError);
    expect((await fixture.open().read()).commitId, saved.commitId);
  });

  test('location references, scoped stop removal and stale parents', () async {
    const location = Target('root', Entity.location, 'new');
    final created = await commands.create(location, CruiseLocation(
        id: 'new', name: 'New', type: CruiseLocationType.stopPoint));
    await commands.update(walk, created, const {Field.locationId: FieldChange.set('new')});
    await expectLater(commands.delete(location), throwsFormatException);
    final removed = await commands.delete(stop);
    expect(removed.cruises.single.excursions.single.stops, isEmpty);
    expect((await commands.delete(stop)).revision, removed.revision);
    await expectLater(commands.create(stop, const ExcursionStop(id: 'stop', name: 'New')),
        throwsFormatException);
    await commands.delete(walk);
    await expectLater(commands.update(walk, initial, const {
      Field.notes: FieldChange.set('Stale'),
    }), throwsStateError);
    await commands.delete(location);
    await commands.delete(root);
    await expectLater(commands.update(root, initial, const {
      Field.title: FieldChange.set('Stale'),
    }), throwsStateError);
  });

  for (final entity in Entity.values.where((e) => e.collection == 'travel')) {
    test('${entity.name} preserves subtype fields, precision and tombstones', () async {
      final target = Target('root', entity, 'item');
      final item = travelItemFromMap({
        'id': 'item', 'type': entity.type, 'start': '2025-01-01',
        'notes': 'Old', 'name': 'Hotel', 'company': 'Keep',
        'price': 3.14159265, 'flightNo': 'F1',
      });
      final before = await commands.create(target, item);
      await commands.update(target, before, const {Field.to: FieldChange.set('Next')});
      final saved = await commands.update(target, before, const {
        Field.notes: FieldChange<String>.clear(),
        Field.price: FieldChange<num>.unchanged(),
      });
      final current = saved.cruises.single.travel.last;
      expect(current.toMap(), {...item.toMap(), 'notes': null, 'to': 'Next',
        'updatedAtUtc': current.updatedAtUtc!.toIso8601String()});
      final deleted = await commands.delete(target);
      expect(deleted.cruises.single.travel.last.deletedAtUtc, isNotNull);
      await expectLater(commands.update(target, saved, const {
        Field.price: FieldChange<num>.clear(),
      }), throwsStateError);
    });
  }

  Future<LocalSnapshot> clear(LocalSnapshot base, {bool confirm = false}) =>
      commands.editPayment(walk, base, price: const FieldChange.clear(),
          currency: const FieldChange.clear(), plan: const FieldChange.clear(),
          confirmRemoval: confirm);

  test('no plan, cancellation, stale and confirmed removal', () async {
    final priced = await commands.editPayment(walk, initial,
        price: const FieldChange.set(12.345), currency: const FieldChange.set('EUR'));
    final empty = await clear(priced);
    expect(empty.cruises.single.excursions.single.price, isNull);
    final unpaid = await commands.editPayment(walk, empty,
        price: const FieldChange.set(12.345), plan: FieldChange.set(plan()));
    await expectLater(clear(unpaid), throwsA(PaymentConflict.confirmationRequired));
    expect((await fixture.open().read()).commitId, unpaid.commitId);
    final changed = await commands.editPayment(walk, unpaid,
        currency: const FieldChange.set('EUR'));
    await expectLater(clear(unpaid, confirm: true), throwsA(PaymentConflict.staleGroup));
    await clear(changed, confirm: true);
    final result = (await fixture.open().read()).cruises.single.excursions.single;
    expect(result.price, isNull);
    expect(result.paymentPlan, isNull);
  });

  for (final (paid, date) in [(true, null), (false, DateTime.utc(2025)),
      (true, DateTime.utc(2025))]) {
    test('payment after confirmation, correction and archive ($paid, $date)', () async {
      final unpaid = await commands.editPayment(walk, initial,
          price: const FieldChange.set(12.345), plan: FieldChange.set(plan()));
      final recorded = plan(paid: paid, date: date);
      final current = await commands.editPayment(walk, unpaid,
          plan: FieldChange.set(recorded));
      await expectLater(clear(unpaid, confirm: true), throwsA(PaymentConflict.recordedPayment));
      await expectLater(commands.editPayment(walk, current, plan: FieldChange.set(plan())),
          throwsA(PaymentConflict.recordedPayment));
      final corrected = await commands.correctPayment(walk, current, part: 0);
      expect(corrected.cruises.single.excursions.single.hasRecordedPayments, isFalse);
      await expectLater(clear(unpaid, confirm: true), throwsA(PaymentConflict.staleGroup));
      await clear(corrected, confirm: true);
      final reloaded = await fixture.open().read();
      expect(reloaded.cruiseState['editHistory'].single['paymentPlan'], recorded.toMap());
      expect(reloaded.cruises.single.excursions.single.paymentPlan, isNull);
    });
  }
}
