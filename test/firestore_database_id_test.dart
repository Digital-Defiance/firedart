import 'dart:async';

import 'package:firedart/firedart.dart';
import 'package:test/test.dart';

import 'emulator_config.dart';

const _timeout = Duration(seconds: 10);
const _named = 'named-db';

/// Advances [events] until an event satisfies [test] and returns it.
Future<T> _next<T>(StreamIterator<T> events, bool Function(T) test) async {
  while (await events.moveNext().timeout(_timeout)) {
    if (test(events.current)) return events.current;
  }
  throw StateError('Stream closed before a matching event arrived');
}

List<String> _ids(List<Document> documents) =>
    documents.map((d) => d.id).toList()..sort();

void main() {
  late Firestore defaultDb;
  late Firestore named;

  setUp(() async {
    await clearFirestore();
    await clearFirestore(databaseId: _named);
    defaultDb = Firestore(projectId, emulator: firestoreEmulator);
    named = Firestore(
      projectId,
      databaseId: _named,
      emulator: firestoreEmulator,
    );
  });

  tearDown(() {
    defaultDb.close();
    named.close();
  });

  group('databaseId', () {
    test('documents are isolated between databases', () async {
      await named.document('iso/a').set({'where': 'named'});
      await defaultDb.document('iso/b').set({'where': 'default'});

      expect(await named.document('iso/a').exists, isTrue);
      expect(await defaultDb.document('iso/a').exists, isFalse);
      expect(await defaultDb.document('iso/b').exists, isTrue);
      expect(await named.document('iso/b').exists, isFalse);
      expect(_ids((await named.collection('iso').get()).toList()), ['a']);
      expect(_ids((await defaultDb.collection('iso').get()).toList()), ['b']);
    });

    test('databaseId: null uses the (default) database', () async {
      final explicitNull = Firestore(
        projectId,
        databaseId: null,
        emulator: firestoreEmulator,
      );
      addTearDown(explicitNull.close);
      final explicitDefault = Firestore(
        projectId,
        databaseId: '(default)',
        emulator: firestoreEmulator,
      );
      addTearDown(explicitDefault.close);
      await defaultDb.document('dflt/a').set({'v': 1});

      expect((await explicitNull.document('dflt/a').get()).map, {'v': 1});
      expect((await explicitDefault.document('dflt/a').get()).map, {'v': 1});
    });

    test('set, update, add and delete write to the named database', () async {
      final c = named.collection('crud');
      await c.document('a').set({'v': 1, 'w': 1});
      await c.document('a').update({'v': 2});
      final added = await c.add({'v': 3});
      expect((await c.document('a').get()).map, {'v': 2, 'w': 1});
      expect((await c.document(added.id).get()).map, {'v': 3});
      expect(await defaultDb.collection('crud').get(), isEmpty);

      await c.document('a').delete();
      expect(await c.document('a').exists, isFalse);
    });

    test('queries run against the named database', () async {
      for (final (id, rank) in [('a', 1), ('b', 2), ('c', 3)]) {
        await named.document('q/$id').set({'rank': rank});
      }
      await defaultDb.document('q/z').set({'rank': 99});

      final c = named.collection('q');
      expect(_ids(await c.where('rank', isGreaterThan: 1).get()), ['b', 'c']);
      expect(
        (await c.orderBy('rank', descending: true).limit(2).get())
            .map((d) => d.id)
            .toList(),
        ['c', 'b'],
      );
      expect(
        await defaultDb.collection('q').where('rank', isEqualTo: 1).get(),
        isEmpty,
      );
    });

    test('streams deliver the named database only', () async {
      await named.document('s/a').set({'rank': 1});
      await defaultDb.document('s/z').set({'rank': 1});

      final collection = StreamIterator(named.collection('s').stream);
      final query = StreamIterator(
        named.collection('s').where('rank', isEqualTo: 1).stream,
      );
      final document = StreamIterator(named.document('s/a').stream);

      expect(_ids(await _next(collection, (l) => l.isNotEmpty)), ['a']);
      expect(_ids(await _next(query, (l) => l.isNotEmpty)), ['a']);
      expect((await _next(document, (d) => d != null))!['rank'], 1);

      await named.document('s/b').set({'rank': 1});
      await defaultDb.document('s/y').set({'rank': 1});
      expect(_ids(await _next(collection, (l) => l.length == 2)), ['a', 'b']);
      expect(_ids(await _next(query, (l) => l.length == 2)), ['a', 'b']);

      await collection.cancel();
      await query.cancel();
      await document.cancel();
    });

    test('batch writes to the named database only', () async {
      await named
          .batch()
          .set(named.document('batch/a'), {'v': 1})
          .create(named.document('batch/b'), {'v': 2})
          .commit()
          .timeout(_timeout);

      expect(_ids((await named.collection('batch').get()).toList()), [
        'a',
        'b',
      ]);
      expect(await defaultDb.collection('batch').get(), isEmpty);
    });

    test('transaction reads and writes the named database only', () async {
      await named.document('txn/counter').set({'n': 1});
      await defaultDb.document('txn/counter').set({'n': 100});

      await named
          .runTransaction((txn) async {
            final n =
                (await txn.get(named.document('txn/counter')))['n'] as int;
            txn.update(named.document('txn/counter'), {'n': n + 1});
            txn.set(named.document('txn/other'), {'n': 0});
          })
          .timeout(_timeout);

      expect((await named.document('txn/counter').get())['n'], 2);
      expect((await defaultDb.document('txn/counter').get())['n'], 100);
      expect(await defaultDb.document('txn/other').exists, isFalse);
    });

    test('a reference field keeps the named database', () async {
      await named.document('ref/target').set({'v': 1});
      await named.document('ref/source').set({
        'link': named.document('ref/target'),
      });

      final link =
          (await named.document('ref/source').get())['link']
              as DocumentReference;
      expect(link.fullPath, contains('databases/$_named/'));
      expect((await link.get())['v'], 1);
    });

    test(
      'path, id and reference work when the id contains "documents"',
      () async {
        final db = Firestore(
          projectId,
          databaseId: 'documents-db',
          emulator: firestoreEmulator,
        );
        addTearDown(db.close);
        await clearFirestore(databaseId: 'documents-db');
        await db.document('a/b').set({'v': 1});

        final documents = (await db.collection('a').get()).toList();
        expect(documents, hasLength(1));
        expect(documents.single.path, '/a/b');
        expect(documents.single.id, 'b');
        expect((await documents.single.reference.get())['v'], 1);
        expect((await db.document('a/b').get()).path, '/a/b');
      },
    );
  });
}
