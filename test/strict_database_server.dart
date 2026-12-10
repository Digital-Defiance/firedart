import 'package:firedart/generated/google/firestore/v1/document.pb.dart' as fs;
import 'package:firedart/generated/google/firestore/v1/firestore.pbgrpc.dart';
import 'package:firedart/generated/google/firestore/v1/write.pb.dart';
import 'package:grpc/grpc.dart';
import 'package:protobuf/well_known_types/google/protobuf/empty.pb.dart';

/// An in-process Firestore server that applies the production rule for
/// database names. The Firestore emulator accepts any name and ignores the
/// `google-cloud-resource-prefix` header, so it cannot show a request that
/// production would reject.
///
/// Every resource name in a request must look like
/// `projects/{project}/databases/{database}[/documents...]`, the
/// `google-cloud-resource-prefix` metadata must be present and name the same
/// database as every resource in the request. Otherwise the call fails with
/// INVALID_ARGUMENT. Valid calls get minimal responses.
class StrictDatabaseServer extends FirestoreServiceBase {
  static final _resourceName = RegExp(
    r'^(projects/[^/]+/databases/[^/]+)(/documents.*)?$',
  );

  /// The `(method, database)` of every accepted request, in arrival order.
  final accepted = <(String, String)>[];

  void _check(ServiceCall call, String method, Iterable<String> names) {
    final prefix = call.clientMetadata?['google-cloud-resource-prefix'];
    if (prefix == null) {
      throw GrpcError.invalidArgument(
        '$method: missing google-cloud-resource-prefix header',
      );
    }
    for (final name in names) {
      final match = _resourceName.firstMatch(name);
      if (match == null) {
        throw GrpcError.invalidArgument('$method: bad resource name "$name"');
      }
      if (match.group(1) != prefix) {
        throw GrpcError.invalidArgument(
          '$method: "$name" does not match resource prefix "$prefix"',
        );
      }
    }
    accepted.add((method, prefix));
  }

  Iterable<String> _writeNames(Iterable<Write> writes) sync* {
    for (final write in writes) {
      if (write.hasUpdate()) yield write.update.name;
      if (write.hasDelete()) yield write.delete;
      if (write.hasTransform()) yield write.transform.document;
    }
  }

  fs.Document _document(String name) =>
      fs.Document()
        ..name = name
        ..fields['field'] = (fs.Value()..stringValue = 'value');

  @override
  Future<fs.Document> getDocument(
    ServiceCall call,
    GetDocumentRequest request,
  ) async {
    _check(call, 'getDocument', [request.name]);
    return _document(request.name);
  }

  @override
  Future<fs.Document> createDocument(
    ServiceCall call,
    CreateDocumentRequest request,
  ) async {
    _check(call, 'createDocument', [request.parent]);
    return _document('${request.parent}/${request.collectionId}/generated');
  }

  @override
  Future<fs.Document> updateDocument(
    ServiceCall call,
    UpdateDocumentRequest request,
  ) async {
    _check(call, 'updateDocument', [request.document.name]);
    return _document(request.document.name);
  }

  @override
  Future<Empty> deleteDocument(
    ServiceCall call,
    DeleteDocumentRequest request,
  ) async {
    _check(call, 'deleteDocument', [request.name]);
    return Empty();
  }

  @override
  Future<ListDocumentsResponse> listDocuments(
    ServiceCall call,
    ListDocumentsRequest request,
  ) async {
    _check(call, 'listDocuments', [request.parent]);
    return ListDocumentsResponse()
      ..documents.add(
        _document('${request.parent}/${request.collectionId}/listed'),
      );
  }

  @override
  Stream<RunQueryResponse> runQuery(
    ServiceCall call,
    RunQueryRequest request,
  ) async* {
    _check(call, 'runQuery', [request.parent]);
    yield RunQueryResponse()
      ..document = _document(
        '${request.parent}/${request.structuredQuery.from.first.collectionId}'
        '/queried',
      );
  }

  @override
  Future<CommitResponse> commit(ServiceCall call, CommitRequest request) async {
    _check(call, 'commit', [request.database, ..._writeNames(request.writes)]);
    return CommitResponse();
  }

  @override
  Future<BeginTransactionResponse> beginTransaction(
    ServiceCall call,
    BeginTransactionRequest request,
  ) async {
    _check(call, 'beginTransaction', [request.database]);
    return BeginTransactionResponse()..transaction = [1, 2, 3];
  }

  @override
  Future<Empty> rollback(ServiceCall call, RollbackRequest request) async {
    _check(call, 'rollback', [request.database]);
    return Empty();
  }

  @override
  Stream<ListenResponse> listen(
    ServiceCall call,
    Stream<ListenRequest> request,
  ) async* {
    await for (final listenRequest in request) {
      final target = listenRequest.addTarget;
      final names = [
        listenRequest.database,
        if (target.hasDocuments()) ...target.documents.documents,
        if (target.hasQuery()) target.query.parent,
      ];
      _check(call, 'listen', names);
      yield ListenResponse()
        ..documentChange =
            (DocumentChange()
              ..document = _document(
                target.hasDocuments()
                    ? target.documents.documents.first
                    : '${target.query.parent}/'
                        '${target.query.structuredQuery.from.first.collectionId}'
                        '/listened',
              )
              ..targetIds.add(target.targetId));
      yield ListenResponse()
        ..targetChange =
            (TargetChange()
              ..targetChangeType = TargetChange_TargetChangeType.CURRENT
              ..targetIds.add(target.targetId));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
