import 'package:firedart/firedart.dart';
import 'package:test/test.dart';

import 'emulator_config.dart';

const _timeout = Duration(seconds: 20);

/// Field names that are not simple identifiers.
const _names = ['1dMj8Dh', 'a.b', 'my field', 'user-id', 'a`b', r'back\slash'];

void main() {
  late Firestore firestore;
  late CollectionReference c;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
    c = firestore.collection('field_path');
  });

  tearDown(() => firestore.close());

  group('update with field names that are not simple identifiers', () {
    for (final name in _names) {
      test('top-level "$name"', () async {
        final d = c.document('top');
        await d.set({'keep': 1, name: 'old'});
        await d.update({name: 'new'}).timeout(_timeout);
        expect((await d.get()).map, {'keep': 1, name: 'new'});
      });

      test('creates a missing document with "$name"', () async {
        final d = c.document('missing');
        await d.update({name: 1}).timeout(_timeout);
        expect((await d.get()).map, {name: 1});
      });

      test('nested "$name" next to a FieldValue', () async {
        final d = c.document('nested');
        await d.set({
          'keep': 1,
          'm': {name: 'old', 'other': 5, 'n': 1},
        });
        await d
            .update({
              'm': {name: 'new', 'n': FieldValue.increment(2)},
            })
            .timeout(_timeout);
        expect((await d.get()).map, {
          'keep': 1,
          'm': {name: 'new', 'other': 5, 'n': 3},
        });
      });

      test('FieldValue at nested "$name"', () async {
        final d = c.document('nested_transform');
        await d.set({
          'm': {name: 1, 'other': 5},
        });
        await d
            .update({
              'm': {name: FieldValue.increment(2), 'plain': 'x'},
            })
            .timeout(_timeout);
        expect((await d.get()).map, {
          'm': {name: 3, 'other': 5, 'plain': 'x'},
        });
      });

      test('FieldValue at top-level "$name"', () async {
        final d = c.document('transform');
        await d.set({name: 1});
        await d.update({name: FieldValue.increment(2)}).timeout(_timeout);
        expect((await d.get()).map, {name: 3});
      });
    }

    test('works in a WriteBatch and a Transaction', () async {
      final b = c.document('batch');
      final t = c.document('txn');
      await b.set({'keep': 1});
      await t.set({'keep': 1});
      await firestore
          .batch()
          .update(b, {'1st': 1, 'a.b': 2, 'x-y': FieldValue.increment(1)})
          .commit()
          .timeout(_timeout);
      await firestore
          .runTransaction((txn) async {
            await txn.get(t);
            txn.update(t, {'1st': 1, 'a.b': 2});
          })
          .timeout(_timeout);
      expect((await b.get()).map, {'keep': 1, '1st': 1, 'a.b': 2, 'x-y': 1});
      expect((await t.get()).map, {'keep': 1, '1st': 1, 'a.b': 2});
    });

    test('still keeps simple nested updates working', () async {
      final d = c.document('simple');
      await d.set({
        'keep': 1,
        'm': {'a': 1, 'b': 2},
      });
      await d.update({
        'm': {'a': 5, 'n': FieldValue.increment(1)},
      });
      expect((await d.get()).map, {
        'keep': 1,
        'm': {'a': 5, 'b': 2, 'n': 1},
      });
    });
  });

  group('queries on field names that are not simple identifiers', () {
    setUp(() async {
      await c.document('x').set({
        '1st': 1,
        'user-id': 'u1',
        'my field': 10,
        'a.b': 5,
        'm': {'1st': 7, 'x-y': 8},
      });
      await c.document('y').set({
        '1st': 2,
        'user-id': 'u2',
        'my field': 20,
        'a.b': 6,
        'm': {'1st': 9, 'x-y': 3},
      });
    });

    Future<List<String>> ids(QueryReference q) async =>
        (await q.get().timeout(_timeout)).map((d) => d.id).toList();

    test('where on a leading-digit field', () async {
      expect(await ids(c.where('1st', isEqualTo: 2)), ['y']);
    });

    test('where on hyphen and space fields', () async {
      expect(await ids(c.where('user-id', isEqualTo: 'u1')), ['x']);
      expect(await ids(c.where('my field', isGreaterThan: 10)), ['y']);
    });

    test('where on a nested path with special segments', () async {
      expect(await ids(c.where('m.1st', isEqualTo: 9)), ['y']);
      expect(await ids(c.where('m.x-y', isEqualTo: 8)), ['x']);
    });

    test('backticks address a field name that contains a dot', () async {
      expect(await ids(c.where('`a.b`', isEqualTo: 6)), ['y']);
    });

    test('orderBy on special fields', () async {
      expect(await ids(c.orderBy('1st', descending: true)), ['y', 'x']);
      expect(await ids(c.orderBy('m.x-y')), ['y', 'x']);
      expect(await ids(c.orderBy('`a.b`', descending: true)), ['y', 'x']);
    });

    test('a query stream sorts by special fields', () async {
      for (final path in ['m.1st', '`a.b`']) {
        final full = await c
            .orderBy(path, descending: true)
            .stream
            .firstWhere((docs) => docs.length == 2)
            .timeout(_timeout);
        expect(full.map((d) => d.id), ['y', 'x'], reason: path);
      }
    });
  });
}
