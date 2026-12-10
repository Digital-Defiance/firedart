import 'dart:async';

import 'package:firedart/firedart.dart';
import 'package:fixnum/fixnum.dart';
import 'package:firedart/generated/google/firestore/v1/document.pb.dart' as fs;
import 'package:firedart/generated/google/firestore/v1/firestore.pbgrpc.dart';
import 'package:firedart/generated/google/firestore/v1/write.pb.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

const _timeout = Duration(seconds: 10);

/// Production Firestore sends query changes incrementally: it sends no RESET
/// when a document changes, moves out of the result, or changes position. The
/// Firestore emulator instead resets the target and resends the whole sorted
/// result after every change, so it cannot exercise the client-side handling
/// of incremental updates. This real gRPC server sends production-style
/// responses under the control of the test.
class _IncrementalListenService extends FirestoreServiceBase {
  final responses = StreamController<ListenResponse>();
  final listening = Completer<ListenRequest>();

  @override
  Stream<ListenResponse> listen(
    ServiceCall call,
    Stream<ListenRequest> request,
  ) async* {
    request.first.then(listening.complete);
    yield* responses.stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ListenResponse _change(String id, int rank, {bool removed = false}) {
  final change =
      DocumentChange()
        ..document =
            (fs.Document()
              ..name =
                  'projects/demo-firedart/databases/(default)/documents/items/$id'
              ..fields['rank'] = (fs.Value()..integerValue = Int64(rank)));
  if (removed) {
    change.removedTargetIds.add(1);
  } else {
    change.targetIds.add(1);
  }
  return ListenResponse()..documentChange = change;
}

ListenResponse _targetChange(TargetChange_TargetChangeType type) =>
    ListenResponse()..targetChange = (TargetChange()..targetChangeType = type);

void main() {
  late _IncrementalListenService service;
  late Server server;
  late Firestore firestore;

  setUp(() async {
    service = _IncrementalListenService();
    server = Server.create(services: [service]);
    await server.serve(address: '127.0.0.1', port: 0);
    firestore = Firestore(
      'demo-firedart',
      emulator: Emulator('127.0.0.1', server.port!),
    );
  });

  tearDown(() async {
    firestore.close();
    await server.shutdown();
  });

  test('sorts, re-sorts and drops documents on incremental updates', () async {
    final events = StreamIterator(
      firestore.collection('items').orderBy('rank').stream,
    );
    final first = events.moveNext();
    await service.listening.future.timeout(_timeout);
    final target = service.listening.future;
    expect(
      (await target).addTarget.query.structuredQuery.orderBy,
      hasLength(1),
    );

    service.responses
      ..add(_targetChange(TargetChange_TargetChangeType.ADD))
      ..add(_change('c', 3))
      ..add(_change('a', 1))
      ..add(_change('b', 2))
      ..add(_targetChange(TargetChange_TargetChangeType.CURRENT));

    Future<List<String>> next(bool Function(List<Document>) test) async {
      while (await events.moveNext().timeout(_timeout)) {
        if (test(events.current)) {
          return events.current.map((d) => d.id).toList();
        }
      }
      throw StateError('closed');
    }

    // The first moveNext was started before any response.
    expect(await first.timeout(_timeout), isTrue);
    expect(await next((l) => l.length == 3), ['a', 'b', 'c']);

    // a moves to the end of the result.
    service.responses.add(_change('a', 4));
    expect(await next((l) => l.last.id == 'a'), ['b', 'c', 'a']);

    // b stops matching the query.
    service.responses.add(_change('b', 2, removed: true));
    expect(await next((l) => l.length == 2), ['c', 'a']);

    await events.cancel();
  });
}
