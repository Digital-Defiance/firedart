import 'package:firedart/firedart.dart';
import 'package:test/test.dart';

import 'emulator_config.dart';

const _timeout = Duration(seconds: 30);

void main() {
  late Firestore firestore;
  late CollectionReference c;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
    c = firestore.collection('fv_numeric');
  });

  tearDown(() => firestore.close());

  List<Firestore> newClients(int count) {
    final clients = [
      for (var i = 0; i < count; i++)
        Firestore(projectId, emulator: firestoreEmulator),
    ];
    addTearDown(() {
      for (final f in clients) {
        f.close();
      }
    });
    return clients;
  }

  group('increment', () {
    test('adds to an existing int and keeps the int type', () async {
      await c.document('a').set({'n': 5, 'keep': 'me'});
      await c
          .document('a')
          .update({'n': FieldValue.increment(3)})
          .timeout(_timeout);
      final doc = await c.document('a').get();
      expect(doc.map, {'n': 8, 'keep': 'me'});
      expect(doc['n'], isA<int>());
    });

    test('adds a double to an int and yields a double', () async {
      await c.document('a').set({'n': 5});
      await c
          .document('a')
          .update({'n': FieldValue.increment(0.5)})
          .timeout(_timeout);
      final doc = await c.document('a').get();
      expect(doc['n'], 5.5);
      expect(doc['n'], isA<double>());
    });

    test('adds to an existing double', () async {
      await c.document('a').set({'n': 1.5});
      await c
          .document('a')
          .update({'n': FieldValue.increment(2)})
          .timeout(_timeout);
      final doc = await c.document('a').get();
      expect(doc['n'], 3.5);
      expect(doc['n'], isA<double>());
    });

    test('a negative operand subtracts', () async {
      await c.document('a').set({'n': 5});
      await c
          .document('a')
          .update({'n': FieldValue.increment(-8)})
          .timeout(_timeout);
      expect((await c.document('a').get())['n'], -3);
    });

    test('a missing field becomes the operand', () async {
      await c.document('a').set({'keep': 1});
      await c
          .document('a')
          .update({
            'i': FieldValue.increment(4),
            'd': FieldValue.increment(2.5),
          })
          .timeout(_timeout);
      final doc = await c.document('a').get();
      expect(doc.map, {'keep': 1, 'i': 4, 'd': 2.5});
      expect(doc['i'], isA<int>());
      expect(doc['d'], isA<double>());
    });

    test('update creates a missing document', () async {
      await c
          .document('new')
          .update({'n': FieldValue.increment(2)})
          .timeout(_timeout);
      expect((await c.document('new').get()).map, {'n': 2});
    });

    test('set creates a missing document', () async {
      await c
          .document('new')
          .set({'n': FieldValue.increment(2), 'plain': 'p'})
          .timeout(_timeout);
      expect((await c.document('new').get()).map, {'n': 2, 'plain': 'p'});
    });

    test('an existing non-numeric field is set to the operand', () async {
      await c.document('a').set({'n': 'text'});
      await c
          .document('a')
          .update({'n': FieldValue.increment(2)})
          .timeout(_timeout);
      expect((await c.document('a').get())['n'], 2);
    });

    test('nested path via set and update', () async {
      await c
          .document('s')
          .set({
            'stats': {'score': FieldValue.increment(1)},
          })
          .timeout(_timeout);
      expect((await c.document('s').get()).map, {
        'stats': {'score': 1},
      });

      await c
          .document('s')
          .update({
            'stats': {'score': FieldValue.increment(10)},
          })
          .timeout(_timeout);
      expect((await c.document('s').get()).map, {
        'stats': {'score': 11},
      });
    });

    test('nested update keeps sibling fields', () async {
      await c.document('s').set({
        'stats': {'score': 1, 'name': 'x'},
        'top': 't',
      });
      await c
          .document('s')
          .update({
            'stats': {'score': FieldValue.increment(1)},
          })
          .timeout(_timeout);
      expect((await c.document('s').get()).map, {
        'stats': {'score': 2, 'name': 'x'},
        'top': 't',
      });
    });

    test('mixes with arrayUnion in one write', () async {
      await c.document('a').set({
        'n': 1,
        'tags': ['x'],
      });
      await c
          .document('a')
          .update({
            'n': FieldValue.increment(1),
            'tags': FieldValue.arrayUnion(['y']),
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {
        'n': 2,
        'tags': ['x', 'y'],
      });
    });
  });

  group('serverTimestamp', () {
    // Generous slack for clock differences between this process and the
    // emulator (same machine, but do not assume exact equality).
    const slack = Duration(seconds: 30);

    test('set stores a timestamp close to now', () async {
      final before = DateTime.now();
      await c
          .document('a')
          .set({'t': FieldValue.serverTimestamp(), 'plain': 1})
          .timeout(_timeout);
      final after = DateTime.now();
      final doc = await c.document('a').get();
      final t = doc['t'] as DateTime;
      expect(t.isAfter(before.subtract(slack)), isTrue);
      expect(t.isBefore(after.add(slack)), isTrue);
      expect(doc['plain'], 1);
    });

    test('update overwrites with a later timestamp and keeps fields', () async {
      await c.document('a').set({'t': DateTime.utc(2000), 'keep': 'me'});
      await c
          .document('a')
          .update({'t': FieldValue.serverTimestamp()})
          .timeout(_timeout);
      final first = (await c.document('a').get())['t'] as DateTime;
      expect(first.isAfter(DateTime.utc(2020)), isTrue);

      await c
          .document('a')
          .update({'t': FieldValue.serverTimestamp()})
          .timeout(_timeout);
      final doc = await c.document('a').get();
      expect((doc['t'] as DateTime).isBefore(first), isFalse);
      expect(doc['keep'], 'me');
    });

    test('update creates a missing document', () async {
      await c
          .document('new')
          .update({'t': FieldValue.serverTimestamp()})
          .timeout(_timeout);
      expect((await c.document('new').get())['t'], isA<DateTime>());
    });

    test('nested path via set and update', () async {
      await c
          .document('s')
          .set({
            'meta': {'created': FieldValue.serverTimestamp(), 'by': 'me'},
          })
          .timeout(_timeout);
      var doc = await c.document('s').get();
      expect(doc['meta']['created'], isA<DateTime>());
      expect(doc['meta']['by'], 'me');

      await c
          .document('s')
          .update({
            'meta': {'updated': FieldValue.serverTimestamp()},
          })
          .timeout(_timeout);
      doc = await c.document('s').get();
      expect(doc['meta']['created'], isA<DateTime>());
      expect(doc['meta']['updated'], isA<DateTime>());
      expect(doc['meta']['by'], 'me');
    });

    test('a serverTimestamp inside a list throws ArgumentError', () async {
      await expectLater(
        Future.sync(
          () => c.document('a').set({
            'l': [FieldValue.serverTimestamp()],
          }),
        ),
        throwsArgumentError,
      );
    });
  });

  group('batch and transaction', () {
    test('batch increments several documents and one twice', () async {
      await c.document('a').set({'n': 1});
      await c.document('b').set({'n': 10});
      await firestore
          .batch()
          .update(c.document('a'), {'n': FieldValue.increment(1)})
          .update(c.document('a'), {'n': FieldValue.increment(1)})
          .update(c.document('b'), {'n': FieldValue.increment(-5)})
          .set(c.document('c'), {
            'n': FieldValue.increment(7),
            't': FieldValue.serverTimestamp(),
          })
          .commit()
          .timeout(_timeout);
      expect((await c.document('a').get())['n'], 3);
      expect((await c.document('b').get())['n'], 5);
      final doc = await c.document('c').get();
      expect(doc['n'], 7);
      expect(doc['t'], isA<DateTime>());
    });

    test('transaction reads, then increments', () async {
      await c.document('a').set({'n': 1, 'copy': 0});
      await firestore
          .runTransaction((txn) async {
            final a = await txn.get(c.document('a'));
            txn.update(c.document('a'), {
              'n': FieldValue.increment(2),
              'copy': a['n'],
            });
          })
          .timeout(_timeout);
      expect((await c.document('a').get()).map, {'n': 3, 'copy': 1});
    });

    test('transaction increments without reading', () async {
      await c.document('a').set({'n': 1});
      await firestore
          .runTransaction((txn) async {
            txn.update(c.document('a'), {'n': FieldValue.increment(4)}).set(
              c.document('b'),
              {'t': FieldValue.serverTimestamp()},
            );
          })
          .timeout(_timeout);
      expect((await c.document('a').get())['n'], 5);
      expect((await c.document('b').get())['t'], isA<DateTime>());
    });
  });

  group('contention', () {
    test('concurrent increments from several clients add up', () async {
      await c.document('a').set({'n': 0});
      final clients = newClients(5);
      await Future.wait([
        for (final client in clients)
          for (var j = 0; j < 20; j++)
            client.collection('fv_numeric').document('a').update({
              'n': FieldValue.increment(1),
            }),
      ]).timeout(_timeout);
      expect((await c.document('a').get())['n'], 100);
    });

    test('concurrent increments on a missing document add up', () async {
      final clients = newClients(5);
      await Future.wait([
        for (final client in clients)
          for (var j = 0; j < 10; j++)
            client.collection('fv_numeric').document('new').update({
              'n': FieldValue.increment(1),
            }),
      ]).timeout(_timeout);
      expect((await c.document('new').get())['n'], 50);
    });

    test('concurrent transactions that only increment add up', () async {
      await c.document('a').set({'n': 0});
      final clients = newClients(5);
      await Future.wait([
        for (final client in clients)
          () async {
            for (var j = 0; j < 10; j++) {
              await client.runTransaction((txn) async {
                txn.update(client.collection('fv_numeric').document('a'), {
                  'n': FieldValue.increment(1),
                });
              });
            }
          }(),
      ]).timeout(_timeout);
      expect((await c.document('a').get())['n'], 50);
    });

    test(
      'concurrent read-then-increment transactions lose no update',
      () async {
        await c.document('a').set({'n': 0});
        final clients = newClients(5);
        await Future.wait([
          for (final client in clients)
            () async {
              for (var j = 0; j < 4; j++) {
                await client.runTransaction((txn) async {
                  final doc = client.collection('fv_numeric').document('a');
                  await txn.get(doc);
                  txn.update(doc, {'n': FieldValue.increment(1)});
                }, maxAttempts: 30);
              }
            }(),
        ]).timeout(const Duration(seconds: 90));
        expect((await c.document('a').get())['n'], 20);
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test('concurrent batches add up', () async {
      await c.document('a').set({'n': 0});
      await c.document('b').set({'n': 0});
      final clients = newClients(5);
      await Future.wait([
        for (final client in clients)
          for (var j = 0; j < 5; j++)
            client
                .batch()
                .update(client.collection('fv_numeric').document('a'), {
                  'n': FieldValue.increment(1),
                })
                .update(client.collection('fv_numeric').document('b'), {
                  'n': FieldValue.increment(2),
                })
                .commit(),
      ]).timeout(_timeout);
      expect((await c.document('a').get())['n'], 25);
      expect((await c.document('b').get())['n'], 50);
    });
  });
}
