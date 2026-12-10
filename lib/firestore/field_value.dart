import 'package:firedart/generated/google/firestore/v1/document.pb.dart';
import 'package:firedart/generated/google/firestore/v1/write.pb.dart';

import 'type_util.dart';

/// A sentinel value for a field in a document write, which the server turns
/// into the actual value.
///
/// Use it as a value in the map passed to [DocumentReference.set],
/// [DocumentReference.update], and the `set`, `create` and `update` methods of
/// [WriteBatch] and [Transaction]. It can be nested in maps. It is not
/// supported inside lists, in queries, or in [DocumentReference.create] and
/// [CollectionReference.add]; those throw an [ArgumentError].
///
/// The server applies the transform atomically, so concurrent writers do not
/// overwrite each other.
class FieldValue {
  final DocumentTransform_FieldTransform Function(String fieldPath) _build;

  FieldValue._(this._build);

  /// Adds [elements] to the array in this field that are not already in it.
  ///
  /// If the field is missing or not an array, it is replaced by an array
  /// containing [elements]. Elements are compared by value.
  factory FieldValue.arrayUnion(List<dynamic> elements) {
    final values = _encodeElements(elements);
    return FieldValue._(
      (path) => DocumentTransform_FieldTransform(
        fieldPath: path,
        appendMissingElements: values,
      ),
    );
  }

  /// Removes every occurrence of [elements] from the array in this field.
  ///
  /// If the field is missing or not an array, it is replaced by an empty
  /// array.
  factory FieldValue.arrayRemove(List<dynamic> elements) {
    final values = _encodeElements(elements);
    return FieldValue._(
      (path) => DocumentTransform_FieldTransform(
        fieldPath: path,
        removeAllFromArray: values,
      ),
    );
  }

  /// Adds [operand] to the number in this field. A negative [operand]
  /// subtracts.
  ///
  /// If the field is missing or not a number, it is set to [operand]. The
  /// result is an integer if both values are integers, otherwise a double.
  /// Concurrent increments are all applied, none is lost.
  factory FieldValue.increment(num operand) {
    final value = TypeUtil.encode(operand);
    return FieldValue._(
      (path) =>
          DocumentTransform_FieldTransform(fieldPath: path, increment: value),
    );
  }

  /// Sets this field to the time at which the server processes the write.
  ///
  /// The field reads back as a [DateTime].
  factory FieldValue.serverTimestamp() => FieldValue._(
    (path) => DocumentTransform_FieldTransform(
      fieldPath: path,
      setToServerValue:
          DocumentTransform_FieldTransform_ServerValue.REQUEST_TIME,
    ),
  );

  static ArrayValue _encodeElements(List<dynamic> elements) =>
      ArrayValue()..values.addAll(elements.map(TypeUtil.encode));

  /// Builds the field transform for the field at [fieldPath]. Used by the
  /// library when encoding writes; not needed in application code.
  DocumentTransform_FieldTransform toTransform(String fieldPath) =>
      _build(fieldPath);
}
