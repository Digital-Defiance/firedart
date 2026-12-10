import 'dart:typed_data';

import 'field_path.dart';
import 'models.dart';

/// Compares decoded Firestore values using the server's ordering:
/// null < bool < number < timestamp < string < bytes < reference < geopoint
/// < array < map.
int compareValues(Object? a, Object? b) {
  final rankA = _typeRank(a);
  final rankB = _typeRank(b);
  if (rankA != rankB) return rankA.compareTo(rankB);
  if (a == null) return 0;
  if (a is bool) return (a ? 1 : 0).compareTo((b as bool) ? 1 : 0);
  if (a is num) return _compareNumbers(a, b as num);
  if (a is DateTime) return a.compareTo(b as DateTime);
  if (a is String) return _compareStrings(a, b as String);
  if (a is Uint8List) {
    return _compareLists<int>(a, b as Uint8List, (x, y) => x.compareTo(y));
  }
  if (a is DocumentReference) {
    return _compareStrings(a.fullPath, (b as DocumentReference).fullPath);
  }
  if (a is GeoPoint) {
    b as GeoPoint;
    final latitude = a.latitude.compareTo(b.latitude);
    return latitude != 0 ? latitude : a.longitude.compareTo(b.longitude);
  }
  if (a is List) return _compareLists<Object?>(a, b as List, compareValues);
  if (a is Map) return _compareMaps(a, b as Map);
  return 0;
}

/// Compares two documents by the values of [fieldPaths] (dot separated,
/// backtick-quoted names allowed,
/// `descending` flags in [descending]), breaking ties by document name in the
/// direction of the last order, like Firestore's implicit `__name__` order.
/// Names compare segment by segment, so documents of different collections
/// (e.g. in a collection group) sort like on the server.
int compareDocuments(
  Document a,
  Document b,
  List<String> fieldPaths,
  List<bool> descending,
) {
  for (var i = 0; i < fieldPaths.length; i++) {
    final result = compareValues(
      _field(a, fieldPaths[i]),
      _field(b, fieldPaths[i]),
    );
    if (result != 0) return descending[i] ? -result : result;
  }
  final result = _comparePaths(a.path, b.path);
  return descending.isNotEmpty && descending.last ? -result : result;
}

int _comparePaths(String a, String b) {
  final segmentsA = a.split('/');
  final segmentsB = b.split('/');
  for (var i = 0; i < segmentsA.length && i < segmentsB.length; i++) {
    final result = _compareStrings(segmentsA[i], segmentsB[i]);
    if (result != 0) return result;
  }
  return segmentsA.length.compareTo(segmentsB.length);
}
Object? _field(Document document, String fieldPath) {
  final parts = parseFieldPath(fieldPath);
  Object? value = document[parts.first];
  for (final part in parts.skip(1)) {
    if (value is! Map) return null;
    value = value[part];
  }
  return value;
}

int _typeRank(Object? value) {
  if (value == null) return 0;
  if (value is bool) return 1;
  if (value is num) return 2;
  if (value is DateTime) return 3;
  if (value is String) return 4;
  if (value is Uint8List) return 5;
  if (value is DocumentReference) return 6;
  if (value is GeoPoint) return 7;
  if (value is List) return 8;
  return 9;
}

int _compareNumbers(num a, num b) {
  // NaN sorts before every other number and equals itself.
  if (a.isNaN || b.isNaN) return a.isNaN ? (b.isNaN ? 0 : -1) : 1;
  return a.compareTo(b);
}

/// Firestore orders strings by UTF-8 bytes, which equals code point order.
int _compareStrings(String a, String b) {
  final runesA = a.runes.iterator;
  final runesB = b.runes.iterator;
  while (true) {
    final hasA = runesA.moveNext();
    final hasB = runesB.moveNext();
    if (!hasA || !hasB) return hasA ? 1 : (hasB ? -1 : 0);
    final result = runesA.current.compareTo(runesB.current);
    if (result != 0) return result;
  }
}

int _compareLists<T>(List<T> a, List<T> b, int Function(T, T) compare) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    final result = compare(a[i], b[i]);
    if (result != 0) return result;
  }
  return a.length.compareTo(b.length);
}

int _compareMaps(Map a, Map b) {
  final keysA = a.keys.cast<String>().toList()..sort(_compareStrings);
  final keysB = b.keys.cast<String>().toList()..sort(_compareStrings);
  for (var i = 0; i < keysA.length && i < keysB.length; i++) {
    var result = _compareStrings(keysA[i], keysB[i]);
    if (result != 0) return result;
    result = compareValues(a[keysA[i]], b[keysB[i]]);
    if (result != 0) return result;
  }
  return keysA.length.compareTo(keysB.length);
}
