import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/period.dart';
import 'package:cruiseplanner/models/ship.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TB-007 Cruise.deckname', () {
    for (final deckname in <String?>['Sun', null]) {
      test('changing only deckname from $deckname to Sky changes equality', () {
        final original = _cruise(deckname);
        final changed = _cruise('Sky');

        expect(original.deckname, deckname);
        expect(changed.deckname, 'Sky');
        expect(changed.toMap(), {...original.toMap(), 'deckname': 'Sky'});
        expect(
          original == changed,
          isFalse,
          reason: 'Cruises differing only in deckname must compare unequal.',
        );
      });

      test('identical values with deckname $deckname compare equal', () {
        final first = _cruise(deckname);
        final second = _cruise(deckname);

        expect(first, isNot(same(second)));
        expect(first, equals(second));
        expect(first.hashCode, second.hashCode);
      });

      test('toMap and fromMap preserve deckname $deckname', () {
        final map = _cruise(deckname).toMap();

        expect(map, containsPair('deckname', deckname));
        expect(Cruise.fromMap(map).deckname, deckname);
      });
    }

    test('copyWith retains or replaces a populated deckname', () {
      final original = _cruise('Sun');
      final changed = original.copyWith(deckname: 'Sky');

      expect(changed.deckname, 'Sky');
      expect(original.deckname, 'Sun');
      expect(original.copyWith().deckname, 'Sun');
    });
  });
}

Cruise _cruise(String? deckname) => Cruise(
  id: 'tb007-cruise',
  title: 'Synthetic cruise',
  ship: const Ship(name: 'Test ship'),
  period: Period(
    start: DateTime.utc(2026, 6, 1),
    end: DateTime.utc(2026, 6, 8),
  ),
  cabinNumber: '801',
  deckNumber: '8',
  deckname: deckname,
  updatedAtUtc: DateTime.utc(2026, 1, 15, 12),
);
