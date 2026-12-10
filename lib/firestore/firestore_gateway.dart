import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:firedart/generated/google/firestore/v1/common.pb.dart';
import 'package:firedart/generated/google/firestore/v1/document.pb.dart' as fs;
import 'package:firedart/generated/google/firestore/v1/firestore.pbgrpc.dart';
import 'package:firedart/generated/google/firestore/v1/query.pb.dart';
import 'package:firedart/generated/google/firestore/v1/write.pb.dart';
import 'package:grpc/grpc.dart';

import '../firedart.dart';
import 'field_path.dart';
import 'value_comparator.dart';

/// Adds credentials to the request [metadata] (for example an `authorization`
/// header) before a request to [uri] is sent.
typedef RequestAuthenticator =
    Future<void>? Function(Map<String, String> metadata, String uri);

/// Internal: the gRPC client behind [Firestore] and the references.
class FirestoreGateway {
  final RequestAuthenticator? _authenticator;

  /// The database path including `/documents`.
  final String database;
  final String _databaseName;
  final Emulator? _emulator;

  final Map<String, _ListenStreamWrapper> _listenStreamCache;

  late FirestoreClient _client;

  late ClientChannel _channel;

  /// Creates a gateway for [projectId] and the optional named [databaseId].
  FirestoreGateway(
    String projectId, {
    String? databaseId,
    RequestAuthenticator? authenticator,
    Emulator? emulator,
  }) : _authenticator = authenticator,
       _emulator = emulator,
       _databaseName =
           'projects/$projectId/databases/${databaseId ?? '(default)'}',
       database =
           'projects/$projectId/databases/${databaseId ?? '(default)'}/documents',
       _listenStreamCache = <String, _ListenStreamWrapper>{} {
    _setupClient(emulator: emulator);
  }

  /// Reads a page of the collection at [path].
  Future<Page<Document>> getCollection(
    String path,
    int pageSize,
    String nextPageToken,
  ) async {
    var request =
        ListDocumentsRequest()
          ..parent = path.substring(0, path.lastIndexOf('/'))
          ..collectionId = path.substring(path.lastIndexOf('/') + 1)
          ..pageSize = pageSize
          ..pageToken = nextPageToken;
    var response = await _client
        .listDocuments(request)
        .catchError(_handleError);
    var documents = response.documents.map(
      (rawDocument) => Document(this, rawDocument),
    );
    return Page(documents, response.nextPageToken);
  }

  /// Listens to the collection at [path].
  Stream<List<Document>> streamCollection(String path) {
    if (_listenStreamCache.containsKey(path)) {
      return _mapCollectionStream(_listenStreamCache[path]!);
    }

    var selector =
        StructuredQuery_CollectionSelector()
          ..collectionId = path.substring(path.lastIndexOf('/') + 1);
    var query = StructuredQuery()..from.add(selector);
    final queryTarget =
        Target_QueryTarget()
          ..parent = path.substring(0, path.lastIndexOf('/'))
          ..structuredQuery = query;
    final target = Target()..query = queryTarget;
    final request =
        ListenRequest()
          ..database = _databaseName
          ..addTarget = target;

    _listenStreamCache[path] = _ListenStreamWrapper.create(
      request,
      (requestStream) => _client.listen(
        requestStream,
        options: CallOptions(
          metadata: {'google-cloud-resource-prefix': _databaseName},
        ),
      ),
      onDone: () => _listenStreamCache.remove(path),
    );

    return _mapCollectionStream(_listenStreamCache[path]!);
  }

  /// Listens to [structuredQuery]; every event is the full current result,
  /// in query order.
  Stream<List<Document>> streamQuery(
    StructuredQuery structuredQuery,
    String fullPath,
  ) {
    // Snapshot the query, so later changes to the QueryReference do not alter
    // a running listener.
    final query = structuredQuery.deepCopy();
    // `#` cannot occur in a Firestore path, so the key never collides with
    // collection or document keys.
    final key = '$fullPath#${base64.encode(query.writeToBuffer())}';
    final fieldPaths = query.orderBy.map((o) => o.field_1.fieldPath).toList();
    final descending =
        query.orderBy
            .map((o) => o.direction == StructuredQuery_Direction.DESCENDING)
            .toList();
    final int Function(Document, Document)? compare =
        fieldPaths.isEmpty
            ? null
            : (a, b) => compareDocuments(a, b, fieldPaths, descending);
    if (!_listenStreamCache.containsKey(key)) {
      final queryTarget =
          Target_QueryTarget()
            ..parent = fullPath.substring(0, fullPath.lastIndexOf('/'))
            ..structuredQuery = query;
      final request =
          ListenRequest()
            ..database = _databaseName
            ..addTarget = (Target()..query = queryTarget);
      _listenStreamCache[key] = _ListenStreamWrapper.create(
        request,
        (requestStream) => _client.listen(
          requestStream,
          options: CallOptions(
            metadata: {'google-cloud-resource-prefix': _databaseName},
          ),
        ),
        onDone: () => _listenStreamCache.remove(key),
      );
    }
    return _mapCollectionStream(_listenStreamCache[key]!, compare: compare);
  }

  /// Creates [document] in the collection at [path], with [documentId] or a
  /// random id if it is null.
  Future<Document> createDocument(
    String path,
    String? documentId,
    fs.Document document,
  ) async {
    var split = path.split('/');
    var parent = split.sublist(0, split.length - 1).join('/');
    var collectionId = split.last;

    var request =
        CreateDocumentRequest()
          ..parent = parent
          ..collectionId = collectionId
          ..documentId = documentId ?? ''
          ..document = document;

    var response = await _client
        .createDocument(request)
        .catchError(_handleError);
    return Document(this, response);
  }

  /// Reads the document at [path], optionally inside [transaction].
  Future<Document> getDocument(path, {List<int>? transaction}) async {
    final request = GetDocumentRequest()..name = path;
    if (transaction != null) request.transaction = transaction;
    var rawDocument = await _client
        .getDocument(request)
        .catchError(_handleError);
    return Document(this, rawDocument);
  }

  /// Applies [writes] atomically, optionally as part of [transaction].
  Future<CommitResponse> commit(
    List<Write> writes, {
    List<int>? transaction,
  }) async {
    final request =
        CommitRequest()
          ..database = _databaseName
          ..writes.addAll(writes);
    if (transaction != null) request.transaction = transaction;
    return await _client.commit(request).catchError(_handleError);
  }

  /// Starts a read-write transaction and returns its id.
  Future<List<int>> beginTransaction({List<int>? retryTransaction}) async {
    final readWrite = TransactionOptions_ReadWrite();
    if (retryTransaction != null) readWrite.retryTransaction = retryTransaction;
    final request =
        BeginTransactionRequest()
          ..database = _databaseName
          ..options = (TransactionOptions()..readWrite = readWrite);
    final response = await _client
        .beginTransaction(request)
        .catchError(_handleError);
    return response.transaction;
  }

  /// Rolls back [transaction].
  Future<void> rollback(List<int> transaction) async {
    final request =
        RollbackRequest()
          ..database = _databaseName
          ..transaction = transaction;
    await _client.rollback(request).catchError(_handleError);
  }

  /// Runs [handler] in a transaction, retrying up to [maxAttempts] times when the
  /// server aborts it.
  Future<T> runTransaction<T>(
    Future<T> Function(Transaction) handler,
    int maxAttempts,
  ) async {
    final random = Random();
    List<int>? previous;
    for (var attempt = 1; ; attempt++) {
      final id = await beginTransaction(retryTransaction: previous);
      final writes = <Write>[];
      var open = true;
      final transaction = Transaction(this, id, writes, () => open);
      try {
        final result = await handler(transaction);
        open = false;
        await commit(writes, transaction: id);
        return result;
      } catch (e) {
        open = false;
        try {
          await rollback(id);
        } catch (_) {
          // Best effort: the transaction may already be gone.
        }
        final aborted = e is GrpcError && e.code == StatusCode.aborted;
        if (!aborted || attempt >= maxAttempts) rethrow;
        previous = id;
        final backoff = min(100 * (1 << (attempt - 1)), 1000);
        await Future.delayed(
          Duration(milliseconds: backoff + random.nextInt(backoff ~/ 2 + 1)),
        );
      }
    }
  }

  /// Updates the fields of [document] at [path]; with [update] the document
  /// must exist.
  Future<void> updateDocument(
    String path,
    fs.Document document,
    bool update,
  ) async {
    document.name = path;

    var request = UpdateDocumentRequest()..document = document;

    if (update) {
      var mask = DocumentMask();
      document.fields.keys.map(quoteFieldName).forEach(mask.fieldPaths.add);
      request.updateMask = mask;
    }

    await _client.updateDocument(request).catchError(_handleError);
  }

  /// Deletes the document at [path].
  Future<void> deleteDocument(String path) => _client
      .deleteDocument(DeleteDocumentRequest()..name = path)
      .catchError(_handleError);

  /// Listens to the document at [path]; emits null when it is deleted.
  Stream<Document?> streamDocument(String path) {
    if (_listenStreamCache.containsKey(path)) {
      return _mapDocumentStream(_listenStreamCache[path]!.stream);
    }

    final documentsTarget = Target_DocumentsTarget()..documents.add(path);
    final target = Target()..documents = documentsTarget;
    final request =
        ListenRequest()
          ..database = _databaseName
          ..addTarget = target;

    _listenStreamCache[path] = _ListenStreamWrapper.create(
      request,
      (requestStream) => _client.listen(
        requestStream,
        options: CallOptions(
          metadata: {'google-cloud-resource-prefix': _databaseName},
        ),
      ),
      onDone: () => _listenStreamCache.remove(path),
    );

    return _mapDocumentStream(_listenStreamCache[path]!.stream);
  }

  /// Runs [structuredQuery] below [fullPath].
  Future<List<Document>> runQuery(
    StructuredQuery structuredQuery,
    String fullPath,
  ) async {
    final runQuery =
        RunQueryRequest()
          ..structuredQuery = structuredQuery
          ..parent = fullPath.substring(0, fullPath.lastIndexOf('/'));
    final response = _client.runQuery(runQuery);
    return await response
        .where((event) => event.hasDocument())
        .map((event) => Document(this, event.document))
        .toList();
  }

  /// Closes the channel and all streams.
  void close() {
    _listenStreamCache.forEach((_, stream) => stream.close());
    _listenStreamCache.clear();
    _channel.shutdown();
  }

  void _setupClient({Emulator? emulator}) {
    // Every call carries the resource prefix, as in the official SDKs.
    final callOptions = CallOptions(
      metadata: {'google-cloud-resource-prefix': _databaseName},
      providers: [if (_authenticator != null) _authenticator],
    );
    _listenStreamCache.clear();
    _channel =
        emulator == null
            ? ClientChannel(
              'firestore.googleapis.com',
              options: ChannelOptions(),
            )
            : ClientChannel(
              emulator.host,
              port: emulator.port,
              options: ChannelOptions(
                credentials: ChannelCredentials.insecure(),
              ),
            );
    _client = FirestoreClient(_channel, options: callOptions);
  }

  void _handleError(e) {
    if (e is GrpcError &&
        [
          StatusCode.unknown,
          StatusCode.unimplemented,
          StatusCode.internal,
          StatusCode.unavailable,
          StatusCode.unauthenticated,
          StatusCode.dataLoss,
        ].contains(e.code)) {
      _setupClient(emulator: _emulator);
    }
    throw e;
  }

  Stream<List<Document>> _mapCollectionStream(
    _ListenStreamWrapper listenRequestStream, {
    int Function(Document, Document)? compare,
  }) {
    List<Document> snapshot() {
      final documents = listenRequestStream.documentMap.values.toList();
      if (compare != null) documents.sort(compare);
      return documents;
    }

    // After a RESET the server resends the whole result set; the snapshot is
    // only emitted once it is complete, so listeners never see a partial list.
    var resetting = false;
    final mapped =
        listenRequestStream.stream
            .where(
              (response) =>
                  response.hasDocumentChange() ||
                  response.hasDocumentRemove() ||
                  response.hasDocumentDelete() ||
                  (response.hasTargetChange() &&
                      (response.targetChange.targetChangeType ==
                              TargetChange_TargetChangeType.RESET ||
                          resetting)),
            )
            .map<List<Document>?>((response) {
              final documentMap = listenRequestStream.documentMap;
              if (response.hasTargetChange()) {
                final type = response.targetChange.targetChangeType;
                if (type == TargetChange_TargetChangeType.RESET) {
                  // The emulator signals a deleted document by resetting the target
                  // and resending the remaining documents.
                  documentMap.clear();
                  resetting = true;
                  return null;
                }
                if (type == TargetChange_TargetChangeType.CURRENT) {
                  resetting = false;
                  return snapshot();
                }
                return null;
              }
              if (response.hasDocumentChange()) {
                final change = response.documentChange;
                if (change.targetIds.isEmpty &&
                    change.removedTargetIds.isNotEmpty) {
                  // The document stopped matching the query.
                  documentMap.remove(change.document.name);
                } else {
                  documentMap[change.document.name] = Document(
                    this,
                    change.document,
                  );
                }
              } else if (response.hasDocumentDelete()) {
                documentMap.remove(response.documentDelete.document);
              } else if (response.hasDocumentRemove()) {
                documentMap.remove(response.documentRemove.document);
              }
              return resetting ? null : snapshot();
            })
            .where((documents) => documents != null)
            .cast<List<Document>>();
    // A stream attached to an already running listener gets no initial
    // snapshot from the server, so replay the current one.
    return Stream<List<Document>>.multi((controller) {
      if (listenRequestStream.snapshotReady) {
        controller.add(snapshot());
      }
      final subscription = mapped.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      controller.onCancel = subscription.cancel;
    }, isBroadcast: true);
  }

  Stream<Document?> _mapDocumentStream(
    Stream<ListenResponse> listenRequestStream,
  ) {
    return listenRequestStream
        .where(
          (response) =>
              response.hasDocumentChange() ||
              response.hasDocumentRemove() ||
              response.hasDocumentDelete(),
        )
        .map(
          (response) =>
              response.hasDocumentChange()
                  ? Document(this, response.documentChange.document)
                  : null,
        );
  }
}

/// The number of retries to attempt when a stream throws an error.
const maxStreamReconnectRetries = 5;

class _ListenStreamWrapper {
  final void Function() onDone;

  final _errors = <_ErrorAndStackTrace>[];
  final ListenRequest _listenRequest;
  final Stream<ListenResponse> Function(Stream<ListenRequest>)
  responseStreamFactory;
  late StreamSubscription<ListenResponse>? _responseStreamSubscription;
  late StreamController<ListenRequest> _listenRequestStreamController;
  late StreamController<ListenResponse> _listenResponseStreamController;
  late Map<String, Document> _documentMap;

  Stream<ListenResponse> get stream => _listenResponseStreamController.stream;

  Map<String, Document> get documentMap => _documentMap;

  /// Whether [documentMap] holds a complete snapshot of the target, so it can
  /// be replayed to a subscriber that attaches later.
  bool snapshotReady = false;

  _ListenStreamWrapper.create(
    this._listenRequest,
    this.responseStreamFactory, {
    required this.onDone,
  }) {
    _documentMap = <String, Document>{};
    _listenResponseStreamController = StreamController<
      ListenResponse
    >.broadcast(
      onListen: () {
        // Only when the response stream is listened to, we start the request stream.
        _retry();
      },
      onCancel: () {
        // We close the request stream if there are no more listeners to the response stream.
        _errors.clear();
        _responseStreamSubscription?.cancel();
        close();
      },
    );
  }

  void _retry() {
    _listenRequestStreamController = StreamController<ListenRequest>();
    final responseStream = responseStreamFactory(
      _listenRequestStreamController.stream,
    );

    _responseStreamSubscription = responseStream.listen(
      (value) {
        // When we receive a new event, we reset the errors, because
        // max connection retries are only incremented for consecutive errors.
        _errors.clear();
        if (value.hasTargetChange()) {
          final type = value.targetChange.targetChangeType;
          if (type == TargetChange_TargetChangeType.RESET) {
            snapshotReady = false;
          }
          if (type == TargetChange_TargetChangeType.CURRENT) {
            snapshotReady = true;
          }
        }
        _listenResponseStreamController.add(value);
      },
      onDone: _listenResponseStreamController.close,
      onError: (error, stackTrace) {
        _responseStreamSubscription!.cancel();
        _responseStreamSubscription = null;

        _errors.add(_ErrorAndStackTrace(error, stackTrace));

        if (_errors.length == maxStreamReconnectRetries) {
          for (var e in _errors) {
            _listenResponseStreamController.addError(e.error, e.stackTrace);
          }
          close();
        } else {
          _retry();
        }
      },
    );
    _listenRequestStreamController.add(_listenRequest);
  }

  void close() {
    _listenRequestStreamController.close();
    _listenResponseStreamController.close();
    onDone();
  }
}

class _ErrorAndStackTrace {
  final Object error;
  final StackTrace? stackTrace;

  _ErrorAndStackTrace(this.error, this.stackTrace);
}
