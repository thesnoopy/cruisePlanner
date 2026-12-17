// Check the original components before applying the offset. DateTime.parse
// normalizes overflow and truncates fractions beyond microsecond precision.
final _timestampParts = RegExp(
  r'^([+-]?\d{4,6})-?(\d\d)-?(\d\d)'
  r'(?:[ T](\d\d)(?::?(\d\d)(?::?(\d\d)(?:[.,]\d{1,6}0*)?)?)?'
  r'(?: ?(?:[zZ]|[+-](\d\d)(?::?(\d\d))?))?)?$',
);

DateTime? tryParsePersistedDateTime(String value) {
  final parts = _timestampParts.firstMatch(value);
  if (parts == null) return null;
  final parsed = DateTime.tryParse(value);
  if (parsed == null) return null;

  int part(int index) => int.parse(parts[index] ?? '0');
  final date = DateTime.utc(part(1), part(2), part(3));
  if (date.year != part(1) ||
      date.month != part(2) ||
      date.day != part(3) ||
      part(4) >= 24 ||
      part(5) >= 60 ||
      part(6) >= 60 ||
      part(7) >= 24 ||
      part(8) >= 60) {
    return null;
  }
  return parsed;
}

DateTime? readNullableUtcDateTime(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value == null) return null;
  final parsed = value is String ? tryParsePersistedDateTime(value) : null;
  if (parsed == null) {
    throw FormatException('Invalid timestamp for $key');
  }
  return parsed.toUtc();
}

String? writeNullableUtcDateTime(DateTime? value) {
  return value?.toUtc().toIso8601String();
}
