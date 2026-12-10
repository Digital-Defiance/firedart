import 'dart:async';

import 'package:firedart/firedart.dart';
import 'package:test/test.dart';

import 'emulator_config.dart';

const _timeout = Duration(seconds: 20);

void main() {
  late Firestore firestore;
  late CollectionReference c;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
    c = firestore.collection('set_merge');
  });

  tearDown(() => firestore.close());

  group('set with merge', () {
    test('creates a missing document', () async {
      await c
          .document('new')
          .set({'a': 1}, const SetOptions(merge: true))
          .timeout(_timeout);
      expect((await c.document('new').get()).map, {'a': 1});
    });

    test('keeps fields that are not in the payload', () async {
      final d = c.document('keep');
      await d.set({'a': 1, 'b': 2});
      await d.set({'b': 3, 'c': 4}, const SetOptions(merge: true));
      expect((await d.get()).map, {'a': 1, 'b': 3, 'c': 4});
    });

    test('without merge set still replaces the document', () async {
      final d = c.document('replace');
      await d.set({'a': 1, 'b': 2});
      await d.set({'b': 3}, const SetOptions());
      expect((await d.get()).map, {'b': 3});
    });

    test('merges nested maps field by field', () async {
      final d = c.document('nested');
      await d.set({
        'm': {
          'x': 1,
          'y': 2,
          'deep': {'p': 1, 'q': 2},
        },
        'other': true,
      });
      await d.set({
        'm': {
          'y': 20,
          'z': 30,
          'deep': {'q': 20},
        },
      }, const SetOptions(merge: true));
      expect((await d.get()).map, {
        'm': {
          'x': 1,
          'y': 20,
          'z': 30,
          'deep': {'p': 1, 'q': 20},
        },
        'other': true,
      });
    });

    test('an empty map in the payload is written as an empty map', () async {
      final d = c.document('emptymap');
      await d.set({
        'm': {'x': 1},
        'k': 1,
      });
      await d.set({'m': {}}, const SetOptions(merge: true));
      expect((await d.get()).map, {'m': {}, 'k': 1});
    });

    test('applies FieldValues on a missing and an existing document', () async {
      final d = c.document('fv');
      await d.set({
        'n': FieldValue.increment(5),
        'tags': FieldValue.arrayUnion(['a']),
      }, const SetOptions(merge: true));
      await d.set({
        'n': FieldValue.increment(2),
        'tags': FieldValue.arrayUnion(['b']),
        'x': 1,
      }, const SetOptions(merge: true));
      expect((await d.get()).map, {
        'n': 7,
        'tags': ['a', 'b'],
        'x': 1,
      });
    });

    test('is delivered to a document stream as one merged snapshot', () async {
      final d = c.document('stream');
      await d.set({'a': 1});
      final events = StreamIterator(d.stream);
      addTearDown(events.cancel);
      expect(await events.moveNext().timeout(_timeout), isTrue);
      expect(events.current?.map, {'a': 1});
      await d.set({'b': 2}, const SetOptions(merge: true));
      expect(await events.moveNext().timeout(_timeout), isTrue);
      expect(events.current?.map, {'a': 1, 'b': 2});
    });

    test('works in a WriteBatch', () async {
      final d = c.document('batch');
      await d.set({'a': 1, 'b': 2});
      await firestore
          .batch()
          .set(d, {'b': 3}, const SetOptions(merge: true))
          .set(c.document('batch2'), {'z': 1}, const SetOptions(merge: true))
          .commit()
          .timeout(_timeout);
      expect((await d.get()).map, {'a': 1, 'b': 3});
      expect((await c.document('batch2').get()).map, {'z': 1});
    });

    test('works in a Transaction', () async {
      final d = c.document('txn');
      await d.set({'a': 1, 'n': 1});
      await firestore
          .runTransaction((txn) async {
            final n = (await txn.get(d))['n'] as int;
            txn.set(d, {'n': n + 1}, const SetOptions(merge: true));
            txn.set(c.document('txn2'), {
              'q': 1,
            }, const SetOptions(merge: true));
          })
          .timeout(_timeout);
      expect((await d.get()).map, {'a': 1, 'n': 2});
      expect((await c.document('txn2').get()).map, {'q': 1});
    });

    group('with keys that are not simple field names', () {
      const merge = SetOptions(merge: true);

      test('merges hyphenated, dotted and nested special keys', () async {
        final d = c.document('special');
        await d.set({
          'keep': 1,
          'user-id': 0,
          'a.b': 0,
          'm': {'x-y': 0, 'other': 5},
        });
        await d.set({
          'user-id': 1,
          'a.b': 2,
          'm': {'x-y': 3},
          '1st field': 4,
        }, merge);
        expect((await d.get()).map, {
          'keep': 1,
          'user-id': 1,
          'a.b': 2,
          'm': {'x-y': 3, 'other': 5},
          '1st field': 4,
        });
      });

      test('works in a WriteBatch', () async {
        final d = c.document('special_batch');
        await d.set({'keep': 1});
        await firestore
            .batch()
            .set(d, {
              'user-id': 1,
              'a.b': 2,
              'm': {'x-y': 3},
            }, merge)
            .commit()
            .timeout(_timeout);
        expect((await d.get()).map, {
          'keep': 1,
          'user-id': 1,
          'a.b': 2,
          'm': {'x-y': 3},
        });
      });

      test('works in a Transaction', () async {
        final d = c.document('special_txn');
        await d.set({'keep': 1});
        await firestore
            .runTransaction((txn) async {
              await txn.get(d);
              txn.set(d, {
                'user-id': 1,
                'a.b': 2,
                'm': {'x-y': 3},
              }, merge);
            })
            .timeout(_timeout);
        expect((await d.get()).map, {
          'keep': 1,
          'user-id': 1,
          'a.b': 2,
          'm': {'x-y': 3},
        });
      });
    });
  });
}
