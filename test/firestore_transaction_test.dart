import 'package:firedart/firedart.dart';
import 'package:grpc/grpc.dart' show StatusCode;
import 'package:test/test.dart';

import 'emulator_config.dart';

const _timeout = Duration(seconds: 10);

class _HandlerFailure implements Exception {}

void main() {
  late Firestore firestore;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
  });

  tearDown(() => firestore.close());

  group('runTransaction', () {
    test('reads, writes and returns the handler result', () async {
      final c = firestore.collection('txn_basic');
      await c.document('a').set({'n': 1, 'keep': 'me'});

      final result = await firestore
          .runTransaction((txn) async {
            final a = await txn.get(c.document('a'));
            txn
                .update(c.document('a'), {'n': a['n'] + 1})
                .set(c.document('b'), {'from': a['n']})
                .create(c.document('c'), {'x': 1});
            return 'done ${a['n']}';
          })
          .timeout(_timeout);

      expect(result, 'done 1');
      expect((await c.document('a').get()).map, {'n': 2, 'keep': 'me'});
      expect((await c.document('b').get()).map, {'from': 1});
      expect((await c.document('c').get()).map, {'x': 1});
    });

    test('delete is applied on commit', () async {
      final c = firestore.collection('txn_delete');
      await c.document('a').set({'n': 1});

      await firestore
          .runTransaction((txn) async {
            await txn.get(c.document('a'));
            txn.delete(c.document('a'));
          })
          .timeout(_timeout);

      expect(await c.document('a').exists, isFalse);
    });

    test('writes are not visible until the handler returns', () async {
      final doc = firestore.document('txn_buffer/a');
      await doc.set({'n': 1});
      Map<String, dynamic>? seenInside;

      await firestore
          .runTransaction((txn) async {
            await txn.get(doc);
            txn.set(doc, {'n': 2});
            seenInside = (await doc.get()).map;
          })
          .timeout(_timeout);

      expect(seenInside, {'n': 1});
      expect((await doc.get()).map, {'n': 2});
    });

    test('a handler exception rolls back and is rethrown unchanged', () async {
      final c = firestore.collection('txn_rollback');
      await c.document('a').set({'n': 1});
      var runs = 0;

      await expectLater(
        firestore
            .runTransaction((txn) async {
              runs++;
              await txn.get(c.document('a'));
              txn.set(c.document('a'), {'n': 2}).set(c.document('b'), {'n': 2});
              throw _HandlerFailure();
            })
            .timeout(_timeout),
        throwsA(isA<_HandlerFailure>()),
      );

      expect(runs, 1);
      expect((await c.document('a').get()).map, {'n': 1});
      expect(await c.document('b').exists, isFalse);
      // The rolled back transaction released its locks.
      await c.document('a').set({'n': 3}).timeout(_timeout);
    });

    test('concurrent read-modify-write transactions all take effect', () async {
      final counter = firestore.document('txn_counter/c');
      await counter.set({'n': 0});
      const count = 5;
      var handlerRuns = 0;

      await Future.wait(
        List.generate(
          count,
          (_) => firestore.runTransaction((txn) async {
            handlerRuns++;
            final n = (await txn.get(counter))['n'] as int;
            txn.update(counter, {'n': n + 1});
          }, maxAttempts: 20),
        ),
      ).timeout(const Duration(seconds: 90));

      expect((await counter.get())['n'], count);
      // The emulator aborts contending transactions (lock timeout), so at
      // least one handler had to run again; see the emulator probe notes.
      expect(handlerRuns, greaterThan(count));
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('create on an existing document fails and applies nothing', () async {
      final c = firestore.collection('txn_create');
      await c.document('exists').set({'n': 1});

      await expectLater(
        firestore
            .runTransaction((txn) async {
              txn.set(c.document('other'), {'n': 2}).create(
                c.document('exists'),
                {'n': 2},
              );
            })
            .timeout(_timeout),
        throwsA(
          isA<GrpcError>().having(
            (e) => e.code,
            'code',
            StatusCode.alreadyExists,
          ),
        ),
      );

      expect(await c.document('other').exists, isFalse);
      expect((await c.document('exists').get()).map, {'n': 1});
    });

    test('get of a missing document throws notFound', () async {
      await expectLater(
        firestore
            .runTransaction((txn) => txn.get(firestore.document('txn/missing')))
            .timeout(_timeout),
        throwsA(
          isA<GrpcError>().having((e) => e.code, 'code', StatusCode.notFound),
        ),
      );
    });

    test('a transaction cannot be used after the handler ends', () async {
      late Transaction escaped;
      await firestore
          .runTransaction((txn) async {
            escaped = txn;
          })
          .timeout(_timeout);

      expect(
        () => escaped.set(firestore.document('txn/late'), {'a': 1}),
        throwsStateError,
      );
      expect(
        () => escaped.get(firestore.document('txn/late')),
        throwsStateError,
      );
    });

    test('a reference from another Firestore instance is rejected', () async {
      final other = Firestore(projectId, emulator: firestoreEmulator);
      addTearDown(other.close);

      await expectLater(
        firestore
            .runTransaction((txn) async {
              txn.set(other.document('txn/x'), {'a': 1});
            })
            .timeout(_timeout),
        throwsArgumentError,
      );
    });

    test('maxAttempts below 1 throws ArgumentError', () {
      expect(
        () => firestore.runTransaction((txn) async {}, maxAttempts: 0),
        throwsArgumentError,
      );
    });
  });
}
