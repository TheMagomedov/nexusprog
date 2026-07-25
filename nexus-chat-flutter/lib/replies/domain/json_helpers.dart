typedef JsonMap = Map<String, dynamic>;

JsonMap? jsonMapOrNull(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map<String, dynamic>(
      (key, item) => MapEntry(key.toString(), item),
    );
  }
  return null;
}

Object? firstJsonValue(JsonMap json, Iterable<String> keys) {
  for (final key in keys) {
    if (json.containsKey(key) && json[key] != null) return json[key];
  }
  return null;
}

String? optionalJsonString(JsonMap json, Iterable<String> keys) {
  final value = firstJsonValue(json, keys);
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') return null;
  return text;
}

String requiredJsonString(
  JsonMap json,
  Iterable<String> keys, {
  required String field,
}) {
  final value = optionalJsonString(json, keys);
  if (value == null) {
    throw FormatException('Missing or empty $field');
  }
  return value;
}

int? optionalJsonInt(JsonMap json, Iterable<String> keys) {
  final value = firstJsonValue(json, keys);
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

bool jsonBool(JsonMap json, Iterable<String> keys, {bool fallback = false}) {
  final value = firstJsonValue(json, keys);
  if (value is bool) return value;
  if (value is num) return value != 0;
  final text = value?.toString().trim().toLowerCase();
  if (text == 'true' || text == '1' || text == 'yes') return true;
  if (text == 'false' || text == '0' || text == 'no') return false;
  return fallback;
}

DateTime? optionalJsonDate(JsonMap json, Iterable<String> keys) {
  final value = firstJsonValue(json, keys);
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is int) {
    return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
  }
  return DateTime.tryParse(value.toString());
}

List<String> jsonStringList(JsonMap json, Iterable<String> keys) {
  final raw = firstJsonValue(json, keys);
  if (raw is! List) return const <String>[];
  final seen = <String>{};
  final result = <String>[];
  for (final value in raw) {
    final text = value?.toString().trim() ?? '';
    if (text.isNotEmpty && seen.add(text)) result.add(text);
  }
  return List<String>.unmodifiable(result);
}
