part of 'local_commands.dart';

enum PaymentConflict implements Exception {
  confirmationRequired, recordedPayment, staleGroup, invalidGroup,
}

_Row _group(_Row row) => {
  for (final key in ['price', 'currency', 'paymentPlan']) key: row[key],
};

void _validatePayment(_Row row) {
  final next = Excursion.fromMap(row);
  final plan = next.paymentPlan;
  final price = next.price;
  if (price?.isFinite == false ||
      (price == null && (next.currency != null || plan != null)) ||
      (plan != null && (plan.parts.isEmpty ||
          next.checkedPaymentPlan(plan, price!) == null))) {
    throw PaymentConflict.invalidGroup;
  }
}

extension PaymentCommands on LocalCommands {
  Future<LocalSnapshot> editPayment(Target target, LocalSnapshot original, {
    FieldChange<num> price = const FieldChange.unchanged(),
    FieldChange<String> currency = const FieldChange.unchanged(),
    FieldChange<ExcursionPaymentPlan> plan = const FieldChange.unchanged(),
    bool confirmRemoval = false,
  }) {
    final before = _paymentRow(target, original);
    final old = Excursion.fromMap(before);
    final desired = <String, dynamic>{
      'price': price.applyTo(old.price),
      'currency': currency.applyTo(old.currency),
      'paymentPlan': plan.applyTo(old.paymentPlan)?.toMap(),
    };
    return _run(target, (edit) {
      final row = target._resolve(edit.root);
      if (_same(_group(row), desired) || _same(_group(before), desired)) return;
      final current = Excursion.fromMap(row);
      final removing = current.paymentPlan != null &&
          (desired['paymentPlan'] == null || desired['price'] == null);
      if (current.hasRecordedPayments &&
          (removing || desired['currency'] != current.currency)) {
        throw PaymentConflict.recordedPayment;
      }
      if (!_same(_group(row), _group(before)) ||
          _correctedSince(edit, original)) {
        throw PaymentConflict.staleGroup;
      }
      if (removing && !confirmRemoval) {
        throw PaymentConflict.confirmationRequired;
      }
      row.addAll(desired);
      _validatePayment(row);
      final next = Excursion.fromMap(row);
      if (current.hasRecordedPayments) {
        final checked = current.checkedPaymentPlan(next.paymentPlan!, next.price!);
        if (checked == null || !_same(checked.toMap(), desired['paymentPlan'])) {
          throw PaymentConflict.recordedPayment;
        }
      }
      edit.save(row);
    });
  }

  /// Explicitly withdraw a mistaken status. Archive the complete prior
  /// group, including date-only records and legacy flags without a date.
  Future<LocalSnapshot> correctPayment(Target target, LocalSnapshot original,
      {required int part}) {
    final before = _paymentRow(target, original);
    final desired = _group(Excursion.fromMap(before).toMap());
    final parts = desired['paymentPlan']?['parts'] as List?;
    if (parts == null || part < 0 || part >= parts.length) {
      throw PaymentConflict.invalidGroup;
    }
    final payment = parts[part] as _Row;
    if (payment['isPaid'] != true && payment['paidOn'] == null) {
      throw PaymentConflict.invalidGroup;
    }
    payment['isPaid'] = false;
    payment['paidOn'] = null;
    return _run(target, (edit) {
      final row = target._resolve(edit.root);
      if (_same(_group(row), desired) && _correctedSince(edit, original)) return;
      if (!_same(_group(row), _group(before)) || _correctedSince(edit, original)) {
        throw PaymentConflict.staleGroup;
      }
      edit.history(row, {..._group(row), 'correctedPart': part});
      row.addAll(desired);
      edit.save(row);
    });
  }
}

_Row _paymentRow(Target target, LocalSnapshot original) {
  if (target.entity != Entity.excursion) throw ArgumentError('Expected excursion');
  return target._from(original);
}

bool _correctedSince(_Edit edit, LocalSnapshot original) {
  final previous = (original.cruiseState['editHistory'] as List?) ?? const [];
  return edit.draft.editHistory.skip(previous.length).any((r) =>
      r['excursion'] == edit.target.id && r.containsKey('correctedPart'));
}
