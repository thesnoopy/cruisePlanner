/// An edit to a nullable field. Only [clear] can request a null value.
final class FieldChange<T extends Object> {
  const FieldChange.unchanged() : isUnchanged = true, _value = null;
  const FieldChange.set(T value) : isUnchanged = false, _value = value;
  const FieldChange.clear() : isUnchanged = false, _value = null;

  final bool isUnchanged;
  final T? _value;

  bool get isClear => !isUnchanged && _value == null;

  /// Compare the draft with the original input, then apply to the latest model.
  static FieldChange<String> text(String? original, String draft) {
    final value = draft.trim();
    if (value == (original?.trim() ?? '')) {
      return const FieldChange.unchanged();
    }
    return value.isEmpty ? const FieldChange.clear() : FieldChange.set(value);
  }

  /// A null result means invalid input. An empty input is a distinct edit.
  /// Comparing the displayed text first avoids rounding an untouched amount.
  static FieldChange<num>? tryNumber({
    required num? original,
    required String initialText,
    required String draft,
    required num? Function(String) parse,
  }) {
    final text = draft.trim();
    if (text == initialText) return const FieldChange.unchanged();
    if (text.isEmpty) return const FieldChange.clear();
    final value = parse(text);
    if (value == null || !value.isFinite) return null;
    if (value == original) return const FieldChange.unchanged();
    return FieldChange.set(value);
  }
}

// Resolve at the declared field type, even for a narrower change such as
// FieldChange<int> applied to a num field currently containing a double.
extension ApplyFieldChange<T extends Object> on FieldChange<T> {
  T? applyTo(T? current, {T? legacy}) {
    if (isUnchanged) return legacy ?? current;
    if (legacy != null) {
      throw ArgumentError('Supply either a legacy value or a field change.');
    }
    return _value;
  }
}
