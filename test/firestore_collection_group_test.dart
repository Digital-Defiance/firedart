import 'dart:async';
import 'package:firedart/firedart.dart';
import 'package:test/test.dart';
import 'emulator_config.dart';

const _timeout = Duration(seconds: 10);

/// Advances [events] until an event satisfies [test] and returns it.
Future<T> _next<T>(StreamIterator<T> events, bool Function(T) test) async {
  while (await events.moveNext().timeout(_timeout)) {
    if (test(events.current)) return events.current;
  }
  throw StateError('Stream closed before a matching event arrived');
}

List<String> _paths(List<Document> documents) =>
    documents.map((d) => d.path).toList();

const _allItems = [
  '/items/r1',
  '/users/u1/items/a',
  '/users/u2/items/b',
  '/users/u1/posts/p1/items/c',
  '/a/b/c/d/items/deep',
];

Future<void> _seed(Firestore firestore) async {
  await firestore.document('items/r1').set({'kind': 'x', 'rank': 5});
  await firestore.document('users/u1/items/a').set({'kind': 'x', 'rank': 3});
  await firestore.document('users/u2/items/b').set({'kind': 'y', 'rank': 1});
  await firestore
      .document('users/u1/posts/p1/items/c')
      .set({'kind': 'x', 'rank': 4});
  await firestore.document('a/b/c/d/items/deep').set({'kind': 'y', 'rank': 2});
  // Decoys: another collection id and a field named like the group.
  await firestore.document('other/o1').set({'kind': 'x', 'rank': 0});
  await firestore
      .document('users/u1/other/o2')
      .set({'kind': 'x', 'items': 'not a collection', 'rank': 0});
}

void main() {
  late Firestore firestore;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
  });

  tearDown(() => firestore.close());

  group('collectionGroup get', () {
    test('returns documents from every parent and depth', () async {
      await _seed(firestore);
      final documents = await firestore.collectionGroup('items').get();
      expect(_paths(documents), unorderedEquals(_allItems));
      final deep = documents.singleWhere((d) => d.id == 'deep');
      expect(deep.reference.path, 'a/b/c/d/items/deep');
      expect((await deep.reference.get())['rank'], 2);
    });

    test('a plain collection query returns only the root collection', () async {
      await _seed(firestore);
      final documents = await firestore.collection('items').get();
      expect(_paths(documents), ['/items/r1']);
    });

    test('supports where', () async {
      await _seed(firestore);
      final documents = await firestore
          .collectionGroup('items')
          .where('kind', isEqualTo: 'x')
          .get();
      expect(
        _paths(documents),
        unorderedEquals([
          '/items/r1',
          '/users/u1/items/a',
          '/users/u1/posts/p1/items/c',
        ]),
      );
    });

    test('supports orderBy and limit across parents', () async {
      await _seed(firestore);
      final ordered = await firestore
          .collectionGroup('items')
          .orderBy('rank')
          .get();
      expect(ordered.map((d) => d.id), ['b', 'deep', 'a', 'c', 'r1']);
      final top = await firestore
          .collectionGroup('items')
          .orderBy('rank', descending: true)
          .limit(2)
          .get();
      expect(top.map((d) => d.id), ['r1', 'c']);
    });

    test('only returns the documents of the configured database', () async {
      final named = Firestore(
        projectId,
        databaseId: 'named-db',
        emulator: firestoreEmulator,
      );
      addTearDown(named.close);
      await _seed(firestore);
      await named.document('x/y/items/named').set({'rank': 1});
      final documents = await named.collectionGroup('items').get();
      expect(_paths(documents), ['/x/y/items/named']);
      expect(await firestore.collectionGroup('items').get(), hasLength(5));
    });

    test('rejects an empty id and an id containing a slash', () {
      expect(() => firestore.collectionGroup(''), throwsArgumentError);
      expect(() => firestore.collectionGroup('a/b'), throwsArgumentError);
    });
  });

  group('collectionGroup stream', () {
    test('delivers the initial documents and later changes', () async {
      await _seed(firestore);
      final plain = StreamIterator(firestore.collection('items').stream);
      final events = StreamIterator(
        firestore.collectionGroup('items').where('kind', isEqualTo: 'x').stream,
      );
      expect(
        _paths(await _next(events, (l) => l.length == 3)),
        unorderedEquals([
          '/items/r1',
          '/users/u1/items/a',
          '/users/u1/posts/p1/items/c',
        ]),
      );
      expect(_paths(await _next(plain, (l) => l.isNotEmpty)), ['/items/r1']);

      await firestore.document('users/u3/items/new').set({'kind': 'x'});
      expect(
        _paths(await _next(events, (l) => l.length == 4)),
        contains('/users/u3/items/new'),
      );

      await firestore.document('users/u1/items/a').update({'kind': 'y'});
      expect(
        _paths(await _next(events, (l) => l.length == 3)),
        isNot(contains('/users/u1/items/a')),
      );

      await firestore.document('users/u3/items/new').delete();
      expect(
        _paths(await _next(events, (l) => l.length == 2)),
        unorderedEquals(['/items/r1', '/users/u1/posts/p1/items/c']),
      );
      // The plain collection listener never saw nested documents.
      await firestore.document('users/u9/items/z').set({'kind': 'x'});
      await _next(events, (l) => l.any((d) => d.id == 'z'));
      expect(_paths(plain.current), ['/items/r1']);
      await events.cancel();
      await plain.cancel();
    });

    test('orders events by orderBy across parents', () async {
      await _seed(firestore);
      final events = StreamIterator(
        firestore.collectionGroup('items').orderBy('rank').stream,
      );
      expect(
        (await _next(events, (l) => l.length == 5)).map((d) => d.id),
        ['b', 'deep', 'a', 'c', 'r1'],
      );
      await firestore.document('users/u3/items/mid').set({'rank': 3.5});
      expect(
        (await _next(events, (l) => l.length == 6)).map((d) => d.id),
        ['b', 'deep', 'a', 'mid', 'c', 'r1'],
      );
      await events.cancel();
    });

    test('breaks ties like the server across parents', () async {
      await firestore.document('a/d/items/1').set({'rank': 1});
      await firestore.document('a-b/d/items/1').set({'rank': 1});
      await firestore.document('a/d/x/y/items/1').set({'rank': 1});
      final query = firestore.collectionGroup('items').orderBy('rank');
      final expected = _paths(await query.get());
      final events = StreamIterator(query.stream);
      expect(_paths(await _next(events, (l) => l.length == 3)), expected);
      await events.cancel();
    });
  });
}
