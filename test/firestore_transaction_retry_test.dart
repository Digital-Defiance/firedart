import 'dart:async';

import 'package:fixnum/fixnum.dart';
import 'package:firedart/firedart.dart';
import 'package:firedart/generated/google/firestore/v1/document.pb.dart' as fs;
import 'package:firedart/generated/google/firestore/v1/firestore.pbgrpc.dart';
import 'package:protobuf/well_known_types/google/protobuf/empty.pb.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

const _timeout = Duration(seconds: 20);

/// A minimal in-process Firestore server with real transaction bookkeeping.
///
/// The Firestore emulator cannot be told to abort a commit at a chosen moment
/// (it aborts through lock timeouts), so the exact retry behavior is checked
/// against this server instead. It keeps one document with a version and
/// aborts a commit when the document changed since the transaction read it,
/// like Firestore's optimistic concurrency, or when scripted to.
class _TransactionService extends FirestoreServiceBase {
  int value = 0;
  int _version = 0;
  int _nextId = 0;
  final _readVersion = <String, int>{};

  /// Aborts the first [abortCommits] commits regardless of versions.
  int abortCommits;

  /// Error returned by every commit when set.
  GrpcError? commitError;

  /// Called after a transaction read, before its commit.
  void Function()? afterRead;

  final begins = <List<int>>[]; // retryTransaction of each BeginTransaction
  final beganIds = <String>[];
  final rollbacks = <String>[];
  int commits = 0;

  _TransactionService({this.abortCommits = 0});

  String _key(List<int> id) => String.fromCharCodes(id);

  void externalWrite(int newValue) {
    value = newValue;
    _version++;
  }

  @override
  Future<BeginTransactionResponse> beginTransaction(
    ServiceCall call,
    BeginTransactionRequest request,
  ) async {
    begins.add(request.options.readWrite.retryTransaction);
    final id = 'txn-${_nextId++}';
    beganIds.add(id);
    return BeginTransactionResponse()..transaction = id.codeUnits;
  }

  @override
  Future<fs.Document> getDocument(
    ServiceCall call,
    GetDocumentRequest request,
  ) async {
    if (request.transaction.isNotEmpty) {
      _readVersion[_key(request.transaction)] = _version;
    }
    final document =
        fs.Document()
          ..name = request.name
          ..fields['n'] = (fs.Value()..integerValue = Int64(value));
    afterRead?.call();
    return document;
  }

  @override
  Future<CommitResponse> commit(ServiceCall call, CommitRequest request) async {
    commits++;
    final error = commitError;
    if (error != null) throw error;
    if (abortCommits > 0) {
      abortCommits--;
      throw GrpcError.aborted('scripted abort');
    }
    final read = _readVersion[_key(request.transaction)];
    if (read != null && read != _version) {
      throw GrpcError.aborted('document changed since it was read');
    }
    for (final write in request.writes) {
      value = write.update.fields['n']!.integerValue.toInt();
      _version++;
    }
    return CommitResponse();
  }

  @override
  Future<Empty> rollback(ServiceCall call, RollbackRequest request) async {
    rollbacks.add(_key(request.transaction));
    return Empty();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _TransactionService service;
  late Server server;
  late Firestore firestore;

  Future<void> start(_TransactionService s) async {
    service = s;
    server = Server.create(services: [service]);
    await server.serve(address: '127.0.0.1', port: 0);
    firestore = Firestore(
      'demo-firedart',
      emulator: Emulator('127.0.0.1', server.port!),
    );
  }

  tearDown(() async {
    firestore.close();
    await server.shutdown();
  });

  Future<int> readAndIncrement(Transaction txn) async {
    final doc = firestore.document('t/doc');
    final n = (await txn.get(doc))['n'] as int;
    txn.set(doc, {'n': n + 1});
    return n + 1;
  }

  test('retries after an abort with retryTransaction set', () async {
    await start(_TransactionService(abortCommits: 1));
    var runs = 0;

    final result = await firestore
        .runTransaction((txn) {
          runs++;
          return readAndIncrement(txn);
        })
        .timeout(_timeout);

    expect(result, 1);
    expect(runs, 2);
    expect(service.value, 1);
    expect(service.begins[0], isEmpty);
    expect(service.begins[1], service.beganIds[0].codeUnits);
    expect(service.rollbacks, [service.beganIds[0]]);
  });

  test('rethrows aborted after exactly maxAttempts handler runs', () async {
    await start(_TransactionService(abortCommits: 1000));
    var runs = 0;

    await expectLater(
      firestore
          .runTransaction((txn) {
            runs++;
            return readAndIncrement(txn);
          }, maxAttempts: 3)
          .timeout(_timeout),
      throwsA(
        isA<GrpcError>().having((e) => e.code, 'code', StatusCode.aborted),
      ),
    );

    expect(runs, 3);
    expect(service.commits, 3);
    expect(service.value, 0);
  });

  test('a handler exception rolls back once and does not retry', () async {
    await start(_TransactionService());
    var runs = 0;

    await expectLater(
      firestore
          .runTransaction((txn) async {
            runs++;
            await readAndIncrement(txn);
            throw StateError('boom');
          })
          .timeout(_timeout),
      throwsStateError,
    );

    expect(runs, 1);
    expect(service.rollbacks, [service.beganIds[0]]);
    expect(service.commits, 0);
  });

  test('a commit error other than aborted is not retried', () async {
    await start(
      _TransactionService()
        ..commitError = GrpcError.failedPrecondition('precondition'),
    );
    var runs = 0;

    await expectLater(
      firestore
          .runTransaction((txn) {
            runs++;
            return readAndIncrement(txn);
          })
          .timeout(_timeout),
      throwsA(
        isA<GrpcError>().having(
          (e) => e.code,
          'code',
          StatusCode.failedPrecondition,
        ),
      ),
    );

    expect(runs, 1);
    expect(service.commits, 1);
  });

  test('a genuine conflict is retried and the result is correct', () async {
    await start(_TransactionService());
    var runs = 0;
    // The first time the transaction reads, another writer changes the
    // document before the transaction commits.
    service.afterRead = () {
      service.afterRead = null;
      service.externalWrite(10);
    };

    final result = await firestore
        .runTransaction((txn) {
          runs++;
          return readAndIncrement(txn);
        })
        .timeout(_timeout);

    expect(runs, 2);
    expect(result, 11);
    expect(service.value, 11);
  });
}
