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
    c = firestore.collection('fv_array');
  });

  tearDown(() => firestore.close());

  group('arrayUnion', () {
    test('set adds new elements and ignores present ones', () async {
      await c
          .document('a')
          .set({
            'tags': FieldValue.arrayUnion([1, 2]),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': [1, 2],
      });

      await c
          .document('a')
          .set({
            'tags': FieldValue.arrayUnion([2, 3]),
            'other': 'x',
          })
          .timeout(_timeout);
      // set replaces the document; the transform runs against the new (empty)
      // document, so only the unioned elements remain.
      expect((await c.document('a').get()).map, {
        'tags': [2, 3],
        'other': 'x',
      });
    });

    test('update adds new elements, dedupes and keeps other fields', () async {
      await c.document('a').set({
        'tags': ['x', 'y'],
        'keep': 'me',
      });
      await c
          .document('a')
          .update({
            'tags': FieldValue.arrayUnion(['y', 'z', 'z']),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': ['x', 'y', 'z'],
        'keep': 'me',
      });
    });

    test('creates the array on a missing field', () async {
      await c.document('a').set({'keep': 1});
      await c
          .document('a')
          .update({
            'tags': FieldValue.arrayUnion(['x']),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'keep': 1,
        'tags': ['x'],
      });
    });

    test('update creates a missing document', () async {
      await c
          .document('new')
          .update({
            'tags': FieldValue.arrayUnion(['x']),
          })
          .timeout(_timeout);
      expect((await c.document('new').get()).map, {
        'tags': ['x'],
      });
    });

    test('replaces an existing non-array field with the array', () async {
      await c.document('a').set({'tags': 'not an array'});
      await c
          .document('a')
          .update({
            'tags': FieldValue.arrayUnion([1]),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': [1],
      });
    });

    test('round-trips ints, strings, maps and references', () async {
      final ref = c.document('target');
      await c
          .document('a')
          .set({
            'v': FieldValue.arrayUnion([
              1,
              'two',
              {'k': 3},
              ref,
            ]),
          })
          .timeout(_timeout);
      final v = (await c.document('a').get())['v'] as List;
      expect(v.sublist(0, 3), [
        1,
        'two',
        {'k': 3},
      ]);
      expect(v[3], ref);
    });
  });

  group('arrayRemove', () {
    test('removes every occurrence of the elements', () async {
      await c.document('a').set({
        'tags': ['a', 'b', 'a', 'c'],
        'keep': true,
      });
      await c
          .document('a')
          .update({
            'tags': FieldValue.arrayRemove(['a', 'c']),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': ['b'],
        'keep': true,
      });
    });

    test('leaves the array unchanged for a missing element', () async {
      await c.document('a').set({
        'tags': ['a'],
      });
      await c
          .document('a')
          .update({
            'tags': FieldValue.arrayRemove(['zzz']),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': ['a'],
      });
    });

    test('on a missing field yields an empty array', () async {
      await c.document('a').set({'keep': 1});
      await c
          .document('a')
          .update({
            'tags': FieldValue.arrayRemove(['a']),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'keep': 1,
        'tags': <dynamic>[],
      });
    });

    test('set applies it to the new document', () async {
      await c
          .document('a')
          .set({
            'tags': FieldValue.arrayRemove(['a']),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {'tags': <dynamic>[]});
    });
  });

  group('nested paths and mixed payloads', () {
    test('set with a transform in a nested map', () async {
      await c
          .document('a')
          .set({
            'a': {
              'tags': FieldValue.arrayUnion(['x']),
              'plain': 1,
            },
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'a': {
          'tags': ['x'],
          'plain': 1,
        },
      });
    });

    test('update with a nested transform keeps sibling fields', () async {
      await c.document('a').set({
        'a': {
          'tags': ['x'],
          'sibling': 's',
        },
        'top': 't',
      });
      await c
          .document('a')
          .update({
            'a': {
              'tags': FieldValue.arrayUnion(['y']),
            },
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'a': {
          'tags': ['x', 'y'],
          'sibling': 's',
        },
        'top': 't',
      });
    });

    test('update with a nested transform creates missing parents', () async {
      await c.document('a').set({'top': 't'});
      await c
          .document('a')
          .update({
            'a': {
              'b': {
                'tags': FieldValue.arrayUnion(['y']),
              },
            },
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'top': 't',
        'a': {
          'b': {
            'tags': ['y'],
          },
        },
      });
    });

    test('update with plain and transform fields in one nested map', () async {
      await c.document('a').set({
        'a': {
          'tags': ['x'],
          'plain': 1,
          'sibling': 's',
        },
      });
      await c
          .document('a')
          .update({
            'a': {
              'plain': 2,
              'tags': FieldValue.arrayUnion(['y']),
            },
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'a': {
          'tags': ['x', 'y'],
          'plain': 2,
          'sibling': 's',
        },
      });
    });

    test('a plain field and a transform in one write both apply', () async {
      await c.document('a').set({
        'tags': ['x'],
        'n': 1,
      });
      await c
          .document('a')
          .update({
            'n': 2,
            'tags': FieldValue.arrayUnion(['y']),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': ['x', 'y'],
        'n': 2,
      });
    });

    test('a write with only transforms leaves other fields alone', () async {
      await c.document('a').set({
        'tags': ['x'],
        'keep': 'me',
        'm': {'k': 1},
      });
      await c
          .document('a')
          .update({
            'tags': FieldValue.arrayRemove(['x']),
            'm': {
              'list': FieldValue.arrayUnion([1]),
            },
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': <dynamic>[],
        'keep': 'me',
        'm': {
          'k': 1,
          'list': [1],
        },
      });
    });
  });

  group('batch and transaction', () {
    test('batch applies transforms and plain writes in one commit', () async {
      await c.document('a').set({
        'tags': ['x'],
      });
      await firestore
          .batch()
          .update(c.document('a'), {
            'tags': FieldValue.arrayUnion(['y']),
          })
          .set(c.document('b'), {
            'tags': FieldValue.arrayUnion(['z']),
            'n': 1,
          })
          .set(c.document('plain'), {'n': 2})
          .commit()
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': ['x', 'y'],
      });
      expect((await c.document('b').get()).map, {
        'tags': ['z'],
        'n': 1,
      });
      expect((await c.document('plain').get()).map, {'n': 2});
    });

    test('batch create applies a transform and fails if it exists', () async {
      await firestore
          .batch()
          .create(c.document('a'), {
            'tags': FieldValue.arrayUnion(['x']),
          })
          .commit()
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': ['x'],
      });
      await expectLater(
        firestore.batch().create(c.document('a'), {
          'tags': FieldValue.arrayUnion(['y']),
        }).commit(),
        throwsA(isA<GrpcError>()),
      );
      expect((await c.document('a').get()).map, {
        'tags': ['x'],
      });
    });

    test('transaction reads, then updates with a transform', () async {
      await c.document('a').set({
        'tags': ['x'],
        'n': 1,
      });
      await firestore
          .runTransaction((txn) async {
            final a = await txn.get(c.document('a'));
            txn.update(c.document('a'), {
              'n': a['n'] + 1,
              'tags': FieldValue.arrayUnion(['y']),
            });
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'tags': ['x', 'y'],
        'n': 2,
      });
    });
  });

  group('contention', () {
    test(
      'concurrent arrayUnion from several clients keeps every element',
      () async {
        await c.document('a').set({'tags': <String>[]});
        final clients = [
          for (var i = 0; i < 5; i++)
            Firestore(projectId, emulator: firestoreEmulator),
        ];
        addTearDown(() {
          for (final f in clients) {
            f.close();
          }
        });
        await Future.wait([
          for (var i = 0; i < clients.length; i++)
            for (var j = 0; j < 4; j++)
              clients[i].collection('fv_array').document('a').update({
                'tags': FieldValue.arrayUnion(['c$i-$j']),
              }),
        ]).timeout(_timeout);
        final tags = (await c.document('a').get())['tags'] as List;
        expect(tags.toSet(), {
          for (var i = 0; i < 5; i++)
            for (var j = 0; j < 4; j++) 'c$i-$j',
        });
        expect(tags.length, 20);
      },
    );

    test(
      'concurrent arrayUnion and arrayRemove of different elements',
      () async {
        await c.document('a').set({
          'tags': ['r0', 'r1', 'r2', 'r3', 'r4'],
        });
        final clients = [
          for (var i = 0; i < 5; i++)
            Firestore(projectId, emulator: firestoreEmulator),
        ];
        addTearDown(() {
          for (final f in clients) {
            f.close();
          }
        });
        await Future.wait([
          for (var i = 0; i < clients.length; i++) ...[
            clients[i].collection('fv_array').document('a').update({
              'tags': FieldValue.arrayRemove(['r$i']),
            }),
            clients[i].collection('fv_array').document('a').update({
              'tags': FieldValue.arrayUnion(['u$i']),
            }),
          ],
        ]).timeout(_timeout);
        final tags = (await c.document('a').get())['tags'] as List;
        expect(tags.toSet(), {for (var i = 0; i < 5; i++) 'u$i'});
        expect(tags.length, 5);
      },
    );
  });

  group('unsupported placements', () {
    test('FieldValue inside a list throws ArgumentError', () async {
      await expectLater(
        Future.sync(
          () => c.document('a').set({
            'l': [
              FieldValue.arrayUnion([1]),
            ],
          }),
        ),
        throwsArgumentError,
      );
    });

    test('FieldValue inside an array element throws ArgumentError', () {
      expect(
        () => FieldValue.arrayUnion([
          FieldValue.arrayUnion([1]),
        ]),
        throwsArgumentError,
      );
    });

    test('add throws ArgumentError', () async {
      await expectLater(
        Future.sync(
          () => c.add({
            'tags': FieldValue.arrayUnion([1]),
          }),
        ),
        throwsArgumentError,
      );
    });

    test('create throws ArgumentError', () async {
      await expectLater(
        Future.sync(
          () => c.document('a').create({
            'tags': FieldValue.arrayUnion([1]),
          }),
        ),
        throwsArgumentError,
      );
    });

    test('where throws ArgumentError', () {
      expect(
        () => c.where('tags', isEqualTo: FieldValue.arrayUnion([1])),
        throwsArgumentError,
      );
    });
  });
}
