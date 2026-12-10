import 'dart:collection';

import 'package:firedart/generated/google/firestore/v1/common.pb.dart';
import 'package:firedart/generated/google/firestore/v1/document.pb.dart' as fs;
import 'package:firedart/generated/google/firestore/v1/query.pb.dart';
import 'package:firedart/generated/google/firestore/v1/write.pb.dart';
import 'package:protobuf/well_known_types/google/protobuf/wrappers.pb.dart';
import 'package:firedart/generated/google/type/latlng.pb.dart';
import 'package:grpc/grpc.dart';
import 'package:meta/meta.dart';

import 'field_path.dart';
import 'field_value.dart';
import 'firestore_gateway.dart';
import 'type_util.dart';

/// A path in the database: either a [CollectionReference], a
/// [DocumentReference] or a [QueryReference]. Obtain one with [Firestore].
abstract class Reference {
  final FirestoreGateway _gateway;
  /// The path relative to the database root, without leading or trailing slashes.
  final String path;

  /// The last segment of [path].
  String get id => path.substring(path.lastIndexOf('/') + 1);

  /// The path including the database name
  /// (`projects/<project>/databases/<database>/documents/<path>`).
  String get fullPath => '${_gateway.database}/$path';

  /// For internal use; get references from [Firestore].
  @internal
  Reference(this._gateway, String path)
      : path = _trimSlashes(path.startsWith(_gateway.database)
            ? path.substring(_gateway.database.length + 1)
            : path);

  /// For internal use; get references from [Firestore].
  @internal
  factory Reference.create(FirestoreGateway gateway, String path) {
    return _trimSlashes(path).split('/').length % 2 == 0
        ? DocumentReference(gateway, path)
        : CollectionReference(gateway, path);
  }

  @override
  bool operator ==(other) =>
      other is Reference &&
      runtimeType == other.runtimeType &&
      fullPath == other.fullPath;

  @override
  int get hashCode => Object.hash(runtimeType, fullPath);

  @override
  String toString() {
    return '$runtimeType: $path';
  }

  fs.Document _encodeMap(Map<String, dynamic> map) {
    var document = fs.Document();
    map.forEach((key, value) {
      document.fields[key] = TypeUtil.encode(value);
    });
    return document;
  }

  /// Splits [map] into the document fields and the [FieldValue] transforms.
  ///
  /// With [deep], nested maps are always split into their leaf fields, so the
  /// mask paths address single fields (used by `set` with merge).
  static _EncodedWrite _encodeWrite(Map<String, dynamic> map,
      {bool deep = false}) {
    final encoded = _EncodedWrite();
    _encodeInto(encoded, map, '', encoded.document.fields, deep);
    return encoded;
  }

  static bool _hasFieldValue(Map map) => map.values.any(
      (value) => value is FieldValue || (value is Map && _hasFieldValue(value)));

  static void _encodeInto(
    _EncodedWrite encoded,
    Map map,
    String prefix,
    Map<String, fs.Value> fields,
    bool deep,
  ) {
    map.forEach((key, value) {
      final quoted = quoteFieldName(key);
      final path = prefix.isEmpty ? quoted : '$prefix.$quoted';
      if (value is FieldValue) {
        encoded.transforms.add(value.toTransform(path));
      } else if (value is Map &&
          (_hasFieldValue(value) || (deep && value.isNotEmpty))) {
        final nested = fs.MapValue();
        _encodeInto(encoded, value, path, nested.fields, deep);
        if (nested.fields.isNotEmpty) {
          fields[key] = fs.Value()..mapValue = nested;
        }
      } else {
        fields[key] = TypeUtil.encode(value);
        encoded.maskPaths.add(path);
      }
    });
  }

  static String _trimSlashes(String path) {
    path = path.startsWith('/') ? path.substring(1) : path;
    return path.endsWith('/') ? path.substring(0, path.length - 2) : path;
  }
}

/// A map split into document fields and [FieldValue] transforms.
class _EncodedWrite {
  final fs.Document document = fs.Document();
  final List<DocumentTransform_FieldTransform> transforms = [];

  /// Paths of the plain (non-transform) values, used as the update mask.
  /// Segments that are not simple field names are backtick-quoted.
  final List<String> maskPaths = [];

  Write toWrite(String name, {bool mask = false}) {
    document.name = name;
    final write = Write()
      ..update = document
      ..updateTransforms.addAll(transforms);
    if (mask) write.updateMask = DocumentMask()..fieldPaths.addAll(maskPaths);
    return write;
  }
}

/// A reference to a collection. Obtain one with `Firestore.collection`.
class CollectionReference extends Reference {
  /// Constructs a [CollectionReference] using [FirestoreGateway] and path.
  ///
  /// Throws [Exception] if path contains odd amount of '/'.
  @internal
  CollectionReference(super.gateway, super.path) {
    if (fullPath.split('/').length % 2 == 1) {
      throw Exception('Path is not a collection: $path');
    }
  }

  /// Returns a query that additionally filters documents by [fieldPath].
  ///
  /// [isNotEqualTo] matches documents whose field exists and differs from the
  /// value; documents without the field are excluded. [notIn] matches
  /// documents whose field exists and equals none of the listed values (at
  /// most 10). Neither can be used with a `null` value, and Firestore only
  /// allows one not-equal/`notIn` filter per query and requires the first
  /// [orderBy] to be on the same field.
  QueryReference where(
    String fieldPath, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    List<Object?>? arrayContainsAny,
    List<Object?>? whereIn,
    List<Object?>? notIn,
    bool isNull = false,
  }) {
    return QueryReference(_gateway, path).where(fieldPath,
        isEqualTo: isEqualTo,
        isNotEqualTo: isNotEqualTo,
        isLessThan: isLessThan,
        isLessThanOrEqualTo: isLessThanOrEqualTo,
        isGreaterThan: isGreaterThan,
        isGreaterThanOrEqualTo: isGreaterThanOrEqualTo,
        arrayContains: arrayContains,
        arrayContainsAny: arrayContainsAny,
        whereIn: whereIn,
        notIn: notIn,
        isNull: isNull);
  }

  /// Returns [CollectionReference] that's additionally sorted by the specified
  /// [fieldPath].
  ///
  /// The field is a [String] representing a single field name.
  /// After a [CollectionReference] order by call, you cannot add any more [orderBy]
  /// calls.
  QueryReference orderBy(String fieldPath, {bool descending = false}) =>
      QueryReference(_gateway, path).orderBy(fieldPath, descending: descending);

  /// Returns [CollectionReference] that's additionally limited to only return up
  /// to the specified number of documents.
  QueryReference limit(int count) => QueryReference(_gateway, path).limit(count);

  /// Returns a reference to the document [id] in this collection. This does
  /// not read anything.
  DocumentReference document(String id) =>
      DocumentReference(_gateway, '$path/$id');

  /// Reads one page of at most [pageSize] documents, starting at
  /// [nextPageToken] (empty for the first page). Use [Page.nextPageToken] to read
  /// the next page.
  Future<Page<Document>> get(
          {int pageSize = 1024, String nextPageToken = ''}) =>
      _gateway.getCollection(fullPath, pageSize, nextPageToken);

  /// Listens to the documents of the collection. Every event is the full
  /// current list of documents.
  Stream<List<Document>> get stream => _gateway.streamCollection(fullPath);

  /// Create a document with a random id.
  Future<Document> add(Map<String, dynamic> map) =>
      _gateway.createDocument(fullPath, null, _encodeMap(map));
}

/// A reference to a document. Obtain one with `Firestore.document` or
/// `CollectionReference.document`. Creating a reference does not read or write
/// anything.
class DocumentReference extends Reference {
  /// For internal use; use `Firestore.document`.
  @internal
  DocumentReference(FirestoreGateway gateway, String path)
      : super(gateway, path) {
    if (fullPath.split('/').length % 2 == 0) {
      throw Exception('Path is not a document: $path');
    }
  }

  /// Returns a reference to the sub-collection [id] of this document.
  CollectionReference collection(String id) {
    return CollectionReference(_gateway, '$path/$id');
  }

  /// Reads the document. Throws a [GrpcError] with code [StatusCode.notFound]
  /// if it does not exist.
  Future<Document> get() => _gateway.getDocument(fullPath);

  /// Deprecated alias of [stream].
  @Deprecated('Use the stream getter instead')
  Stream<Document?> subscribe() => stream;

  /// Listens to the document. Emits the document when it changes and `null`
  /// when it is deleted.
  Stream<Document?> get stream => _gateway.streamDocument(fullPath);

  /// Check if a document exists.
  Future<bool> get exists async {
    try {
      await get();
      return true;
    } on GrpcError catch (e) {
      if (e.code == StatusCode.notFound) {
        return false;
      } else {
        rethrow;
      }
    }
  }

  /// Create a document if it doesn't exist, otherwise throw exception.
  Future<Document> create(Map<String, dynamic> map) => _gateway.createDocument(
      fullPath.substring(0, fullPath.lastIndexOf('/')), id, _encodeMap(map));

  /// Create or update a document.
  /// In the case of an update, any fields not referenced in the payload will be deleted.
  ///
  /// With `SetOptions(merge: true)` the fields in [map] are merged into the
  /// existing document instead: other fields are kept, nested maps are merged
  /// field by field, and the document is created if it does not exist.
  ///
  /// Values in [map] can be [FieldValue]s, which the server applies to the
  /// new document. The write is then sent as a commit instead of an update.
  Future<void> set(Map<String, dynamic> map, [SetOptions? options]) async {
    final merge = options?.merge ?? false;
    final encoded = Reference._encodeWrite(map, deep: merge);
    if (!merge && encoded.transforms.isEmpty) {
      return _gateway.updateDocument(fullPath, encoded.document, false);
    }
    await _gateway.commit([encoded.toWrite(fullPath, mask: merge)]);
  }

  /// Create or update a document.
  /// In case of an update, fields not referenced in the payload will remain unchanged.
  ///
  /// Values in [map] can be [FieldValue]s, which the server applies to the
  /// current value of the field. A map that contains [FieldValue]s replaces
  /// only its plain fields, so its other fields and the sibling fields are
  /// kept; without [FieldValue]s a top-level map replaces the existing map.
  Future<void> update(Map<String, dynamic> map) async {
    final encoded = Reference._encodeWrite(map);
    if (encoded.transforms.isEmpty) {
      return _gateway.updateDocument(fullPath, encoded.document, true);
    }
    await _gateway.commit([encoded.toWrite(fullPath, mask: true)]);
  }

  /// Deletes a document.
  Future<void> delete() async => await _gateway.deleteDocument(fullPath);
}

/// Write operations shared by [WriteBatch] and [Transaction].
///
/// The write methods behave like their [DocumentReference] counterparts, which
/// differs from the official SDKs: [update] creates the document if it does
/// not exist.
///
/// Values in the maps can be [FieldValue]s, which the server applies
/// atomically. In [update], a nested map that contains [FieldValue]s replaces
/// only its plain fields and keeps its other fields.
abstract class _WriteBuffer<T extends _WriteBuffer<T>> {
  final FirestoreGateway _gateway;
  final List<Write> _writes;

  _WriteBuffer(this._gateway, this._writes);

  /// Creates or replaces [document]. Fields not in [map] are deleted.
  ///
  /// With `SetOptions(merge: true)` the fields in [map] are merged into the
  /// existing document instead, like [DocumentReference.set].
  T set(
    DocumentReference document,
    Map<String, dynamic> map, [
    SetOptions? options,
  ]) {
    final merge = options?.merge ?? false;
    return _add(
      document,
      (name) =>
          Reference._encodeWrite(map, deep: merge).toWrite(name, mask: merge),
    );
  }

  /// Creates [document]. The commit fails with a [GrpcError] with code
  /// [StatusCode.alreadyExists] if the document exists.
  T create(DocumentReference document, Map<String, dynamic> map) => _add(
        document,
        (name) => Reference._encodeWrite(map).toWrite(name)
          ..currentDocument = (Precondition()..exists = false),
      );

  /// Writes the fields in [map] to [document], leaving other fields
  /// unchanged. Creates the document if it does not exist.
  T update(DocumentReference document, Map<String, dynamic> map) => _add(
        document,
        (name) => Reference._encodeWrite(map).toWrite(name, mask: true),
      );

  /// Deletes [document]. Does nothing if the document does not exist.
  T delete(DocumentReference document) =>
      _add(document, (name) => Write()..delete = name);

  void _checkOpen();

  T _add(DocumentReference document, Write Function(String) build) {
    _checkOpen();
    if (!identical(document._gateway, _gateway)) {
      throw ArgumentError.value(
        document,
        'document',
        'belongs to a different Firestore instance',
      );
    }
    _writes.add(build(document.fullPath));
    return this as T;
  }
}

/// Accumulates writes and applies them atomically with [commit].
///
/// Obtain one with `Firestore.batch()`. Either all writes are applied or none.
/// A batch can be committed only once. The server limits the number of writes
/// per batch (500 at the time of writing).
class WriteBatch extends _WriteBuffer<WriteBatch> {
  bool _committed = false;

  /// For internal use; use `Firestore.batch`.
  @internal
  WriteBatch(FirestoreGateway gateway) : super(gateway, []);

  /// Sends all writes in one atomic request. Throws [StateError] if the batch
  /// was already committed. An empty batch completes without a request.
  Future<void> commit() async {
    _checkOpen();
    _committed = true;
    if (_writes.isEmpty) return;
    await _gateway.commit(_writes);
  }

  @override
  void _checkOpen() {
    if (_committed) throw StateError('This WriteBatch was already committed');
  }
}

/// A set of reads and buffered writes that is applied atomically.
///
/// Passed to the handler of `Firestore.runTransaction`; do not create one
/// directly. Writes are buffered and sent in one commit after the handler
/// returns. Do all reads with [get] before the writes. A transaction can only
/// be used while its handler is running; afterwards every method throws
/// [StateError].
class Transaction extends _WriteBuffer<Transaction> {
  final List<int> _id;
  final bool Function() _isOpen;

  /// Used by `Firestore.runTransaction`. [writes] is the buffer the caller
  /// commits, and [isOpen] tells whether the transaction can still be used.
  @internal
  Transaction(
    FirestoreGateway gateway,
    this._id,
    List<Write> writes,
    this._isOpen,
  ) : super(gateway, writes);

  /// Reads [document] as part of the transaction. Throws a [GrpcError] with
  /// code [StatusCode.notFound] if it does not exist, like
  /// [DocumentReference.get].
  Future<Document> get(DocumentReference document) {
    _checkOpen();
    if (!identical(document._gateway, _gateway)) {
      throw ArgumentError.value(
        document,
        'document',
        'belongs to a different Firestore instance',
      );
    }
    return _gateway.getDocument(document.fullPath, transaction: _id);
  }

  @override
  void _checkOpen() {
    if (!_isOpen()) {
      throw StateError('This Transaction is no longer active');
    }
  }
}

/// A snapshot of a document. Read fields with [map] or the `[]` operator.
class Document {
  final FirestoreGateway _gateway;
  final fs.Document _rawDocument;

  /// For internal use; documents are returned by the references.
  @internal
  Document(this._gateway, this._rawDocument);

  /// The last segment of [path].
  String get id => path.substring(path.lastIndexOf('/') + 1);

  /// The path of the document relative to the database root, starting with a
  /// slash (for example `/users/alice`).
  String get path {
    final name = _rawDocument.name;
    // The database id may itself contain "/documents" or start with it.
    return name.startsWith(_gateway.database)
        ? name.substring(_gateway.database.length)
        : name.substring(name.indexOf('/documents') + 10);
  }

  /// When the document was created, as reported by the server.
  DateTime get createTime => _rawDocument.createTime.toDateTime();

  /// When the document was last updated, as reported by the server.
  DateTime get updateTime => _rawDocument.updateTime.toDateTime();

  /// All fields of the document, decoded.
  Map<String, dynamic> get map =>
      _rawDocument.fields.map((key, _) => MapEntry(key, this[key]));

  /// A reference to this document.
  DocumentReference get reference => DocumentReference(_gateway, path);

  /// The decoded value of the field [key], or null if the document has no such
  /// field. Values are `null`, `bool`, `int`, `double`, `String`, `DateTime`,
  /// `Uint8List`, [DocumentReference], [GeoPoint], `List` or `Map`.
  dynamic operator [](String key) {
    if (!_rawDocument.fields.containsKey(key)) return null;
    return TypeUtil.decode(_rawDocument.fields[key]!, _gateway);
  }

  @override
  String toString() => '$path $map';
}

/// Options for `set`.
class SetOptions {
  /// Whether to merge the data into the existing document instead of
  /// replacing it. The document is created if it does not exist, which sets
  /// this apart from `update` in the official SDKs.
  final bool merge;

  /// Creates options; [merge] defaults to false.
  const SetOptions({this.merge = false});
}

/// A geographic location, as latitude and longitude in degrees.
class GeoPoint {
  /// The latitude in degrees.
  final double latitude;
  /// The longitude in degrees.
  final double longitude;

  /// Creates a location at [latitude] and [longitude].
  const GeoPoint(this.latitude, this.longitude);

  /// Creates the [GeoPoint] instance using [LatLng].
  GeoPoint.fromLatLng(LatLng value) : this(value.latitude, value.longitude);

  @override
  String toString() => 'lat: $latitude, lon: $longitude';

  /// Creates the [LatLng] instance corresponding this geo point.
  LatLng toLatLng() => LatLng()
    ..latitude = latitude
    ..longitude = longitude;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GeoPoint &&
          runtimeType == other.runtimeType &&
          latitude == other.latitude &&
          longitude == other.longitude;

  @override
  int get hashCode => latitude.hashCode ^ longitude.hashCode;
}

/// A page of results of a paged read, for example `CollectionReference.get`.
class Page<T> extends ListBase<T> {
  final _list = <T>[];
  /// The token to pass to the next `get` call; empty on the last page.
  final String nextPageToken;

  /// Whether another page follows this one.
  bool get hasNextPage => nextPageToken.isNotEmpty;

  @override
  int get length => _list.length;

  @override
  set length(int newLength) => _list.length = newLength;

  @override
  T operator [](int index) => _list[index];

  @override
  void operator []=(int index, T value) => _list[index] = value;

  /// Creates a page with the given items and [nextPageToken].
  Page(Iterable<T> iterable, this.nextPageToken) {
    _list.addAll(iterable);
  }
}

/// A query on a collection or collection group. Obtain one with
/// `CollectionReference.where`, `orderBy`, `limit` or `Firestore.collectionGroup`.
class QueryReference extends Reference {
  final StructuredQuery _structuredQuery = StructuredQuery();

  /// For internal use; use `CollectionReference.where` and friends.
  @internal
  QueryReference(super.gateway, super.path) {
    _structuredQuery.from
        .add(StructuredQuery_CollectionSelector()..collectionId = id);
  }

  /// A query over every collection with the id [collectionId] in the database.
  @internal
  QueryReference.collectionGroup(FirestoreGateway gateway, String collectionId)
      : super(gateway, collectionId) {
    _structuredQuery.from.add(StructuredQuery_CollectionSelector()
      ..collectionId = collectionId
      ..allDescendants = true);
  }

  /// Returns a query that additionally filters documents by [fieldPath].
  ///
  /// [isNotEqualTo] matches documents whose field exists and differs from the
  /// value; documents without the field are excluded. [notIn] matches
  /// documents whose field exists and equals none of the listed values (at
  /// most 10). Neither can be used with a `null` value, and Firestore only
  /// allows one not-equal/`notIn` filter per query and requires the first
  /// [orderBy] to be on the same field.
  QueryReference where(
    String fieldPath, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    List<Object?>? arrayContainsAny,
    List<Object?>? whereIn,
    List<Object?>? notIn,
    bool isNull = false,
  }) {
    if (isEqualTo != null) {
      _addFilter(fieldPath, isEqualTo,
          operator: StructuredQuery_FieldFilter_Operator.EQUAL);
    }
    if (isNotEqualTo != null) {
      _addFilter(fieldPath, isNotEqualTo,
          operator: StructuredQuery_FieldFilter_Operator.NOT_EQUAL);
    }
    if (isLessThan != null) {
      _addFilter(fieldPath, isLessThan,
          operator: StructuredQuery_FieldFilter_Operator.LESS_THAN);
    }
    if (isLessThanOrEqualTo != null) {
      _addFilter(fieldPath, isLessThanOrEqualTo,
          operator: StructuredQuery_FieldFilter_Operator.LESS_THAN_OR_EQUAL);
    }
    if (isGreaterThan != null) {
      _addFilter(fieldPath, isGreaterThan,
          operator: StructuredQuery_FieldFilter_Operator.GREATER_THAN);
    }
    if (isGreaterThanOrEqualTo != null) {
      _addFilter(fieldPath, isGreaterThanOrEqualTo,
          operator: StructuredQuery_FieldFilter_Operator.GREATER_THAN_OR_EQUAL);
    }
    if (arrayContains != null) {
      _addFilter(fieldPath, arrayContains,
          operator: StructuredQuery_FieldFilter_Operator.ARRAY_CONTAINS);
    }
    if (arrayContainsAny != null) {
      _addFilter(fieldPath, arrayContainsAny,
          operator: StructuredQuery_FieldFilter_Operator.ARRAY_CONTAINS_ANY);
    }
    if (whereIn != null) {
      _addFilter(fieldPath, whereIn,
          operator: StructuredQuery_FieldFilter_Operator.IN);
    }
    if (notIn != null) {
      _addFilter(fieldPath, notIn,
          operator: StructuredQuery_FieldFilter_Operator.NOT_IN);
    }
    if (isNull) {
      _addFilter(fieldPath, null);
    }

    return this;
  }

  /// Returns [QueryReference] that's additionally sorted by the specified
  /// [fieldPath].
  ///
  /// The field is a [String] representing a single field name.
  /// After a [QueryReference] order by call, you cannot add any more [orderBy]
  /// calls.
  QueryReference orderBy(
    String fieldPath, {
    bool descending = false,
  }) {
    final order = StructuredQuery_Order();
    order.field_1 = StructuredQuery_FieldReference()
      ..fieldPath = quoteFieldPath(fieldPath);
    order.direction = descending
        ? StructuredQuery_Direction.DESCENDING
        : StructuredQuery_Direction.ASCENDING;
    _structuredQuery.orderBy.add(order);
    return this;
  }

  /// Returns [QueryReference] that's additionally limited to only return up
  /// to the specified number of documents.
  QueryReference limit(int count) {
    _structuredQuery.limit = Int32Value()..value = count;
    return this;
  }

  /// Runs the query and returns the matching documents.
  Future<List<Document>> get() => _gateway.runQuery(_structuredQuery, fullPath);

  /// Listens to the documents matching this query (including [where],
  /// [orderBy] and [limit]).
  ///
  /// Every event is the full current result, ordered like the query. Events
  /// are emitted when matching documents are added, modified or removed, and
  /// when documents start or stop matching. The stream is closed when the last
  /// listener cancels and retries when the connection fails. Changes made to
  /// this [QueryReference] after calling [stream] do not affect a running
  /// stream.
  Stream<List<Document>> get stream =>
      _gateway.streamQuery(_structuredQuery, fullPath);

  void _addFilter(String fieldPath, Object? value,
      {StructuredQuery_FieldFilter_Operator? operator}) {
    var queryFilter = StructuredQuery_Filter();
    if (value == null || operator == null) {
      var filter = StructuredQuery_UnaryFilter();
      filter.op = StructuredQuery_UnaryFilter_Operator.IS_NULL;
      filter.field_2 = StructuredQuery_FieldReference()
        ..fieldPath = quoteFieldPath(fieldPath);

      queryFilter.unaryFilter = filter;
    } else {
      var filter = StructuredQuery_FieldFilter();
      filter.op = operator;
      filter.value = TypeUtil.encode(value);

      final fieldReference = StructuredQuery_FieldReference()
        ..fieldPath = quoteFieldPath(fieldPath);
      filter.field_1 = fieldReference;

      queryFilter.fieldFilter = filter;
    }

    StructuredQuery_CompositeFilter compositeFilter;
    if (_structuredQuery.hasWhere() &&
        _structuredQuery.where.hasCompositeFilter()) {
      compositeFilter = _structuredQuery.where.compositeFilter;
    } else {
      compositeFilter = StructuredQuery_CompositeFilter()
        ..op = StructuredQuery_CompositeFilter_Operator.AND;
    }

    compositeFilter.filters.add(queryFilter);
    _structuredQuery.where = StructuredQuery_Filter()
      ..compositeFilter = compositeFilter;
  }
}
