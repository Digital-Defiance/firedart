import 'package:firedart/firedart.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import 'emulator_config.dart';

const _timeout = Duration(seconds: 10);

void main() {
  late Firestore firestore;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
  });

  tearDown(() => firestore.close());

  group('WriteBatch', () {
    test('applies set, create, update and delete across documents', () async {
      final c = firestore.collection('batch_ops');
      await c.document('set').set({'a': 1, 'b': 2});
      await c.document('upd').set({'a': 1, 'b': 2});
      await c.document('del').set({'a': 1});

      await firestore
          .batch()
          .set(c.document('set'), {'a': 10})
          .create(c.document('new'), {'x': 'y'})
          .update(c.document('upd'), {'a': 10})
          .delete(c.document('del'))
          .commit()
          .timeout(_timeout);

      expect((await c.document('set').get()).map, {'a': 10});
      expect((await c.document('new').get()).map, {'x': 'y'});
      expect((await c.document('upd').get()).map, {'a': 10, 'b': 2});
      expect(await c.document('del').exists, isFalse);
    });

    test(
      'is atomic: a failing write leaves the other writes unapplied',
      () async {
        final c = firestore.collection('batch_atomic');
        await c.document('existing').set({'v': 1});

        final batch = firestore.batch().set(c.document('x'), {'v': 1}).create(
          c.document('existing'),
          {'v': 2},
        );

        await expectLater(
          batch.commit().timeout(_timeout),
          throwsA(
            isA<GrpcError>().having(
              (e) => e.code,
              'code',
              StatusCode.alreadyExists,
            ),
          ),
        );
        expect(await c.document('x').exists, isFalse);
        expect((await c.document('existing').get()).map, {'v': 1});
      },
    );

    test('update creates a missing document', () async {
      final doc = firestore.collection('batch_update_missing').document('d');
      await firestore.batch().update(doc, {'a': 1}).commit().timeout(_timeout);
      expect((await doc.get()).map, {'a': 1});
    });

    test('an empty batch commits', () async {
      await firestore.batch().commit().timeout(_timeout);
    });

    test('a second commit throws StateError', () async {
      final doc = firestore.collection('batch_twice').document('d');
      final batch = firestore.batch().set(doc, {'a': 1});
      await batch.commit().timeout(_timeout);
      await expectLater(batch.commit(), throwsStateError);
      expect(() => batch.set(doc, {'a': 2}), throwsStateError);
    });

    test('rejects references from another Firestore instance', () async {
      final other = Firestore(projectId, emulator: firestoreEmulator);
      addTearDown(other.close);
      final foreign = other.collection('batch_foreign').document('d');
      expect(
        () => firestore.batch().set(foreign, {'a': 1}),
        throwsArgumentError,
      );
      expect(() => firestore.batch().delete(foreign), throwsArgumentError);
    });

    test('a collection stream sees both documents of a batch', () async {
      final c = firestore.collection('batch_stream');
      final seen = c.stream
          .firstWhere((docs) => docs.length == 2)
          .timeout(_timeout);
      await firestore
          .batch()
          .set(c.document('a'), {'n': 1})
          .set(c.document('b'), {'n': 2})
          .commit()
          .timeout(_timeout);
      final docs = await seen;
      expect(docs.map((d) => d.id).toSet(), {'a', 'b'});
    });
  });
}
