import 'dart:async';

import 'package:firedart/firedart.dart';
import 'package:test/test.dart';

import 'emulator_config.dart';
import 'severable_proxy.dart';

const _timeout = Duration(seconds: 10);

/// Advances [events] until an event satisfies [test] and returns it.
Future<T> _next<T>(StreamIterator<T> events, bool Function(T) test) async {
  while (await events.moveNext().timeout(_timeout)) {
    if (test(events.current)) return events.current;
  }
  throw StateError('Stream closed before a matching event arrived');
}

List<String> _ids(List<Document> documents) =>
    documents.map((d) => d.id).toList();

void main() {
  late Firestore firestore;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
  });

  tearDown(() => firestore.close());

  group('Query stream', () {
    test('emits events for a query with a limit (#69)', () async {
      final collection = firestore.collection('q_limit');
      await collection.document('a').set({'rank': 1});
      await collection.document('b').set({'rank': 2});
      await collection.document('c').set({'rank': 3});
      final events = StreamIterator(collection.orderBy('rank').limit(2).stream);
      expect(_ids(await _next(events, (l) => l.length == 2)), ['a', 'b']);
      await collection.document('a').update({'rank': 10});
      expect(
        _ids(await _next(events, (l) => l.length == 2 && l[0].id == 'b')),
        ['b', 'c'],
      );
      await events.cancel();
    });

    test('emits events for a where query with a limit', () async {
      final collection = firestore.collection('q_where_limit');
      await collection.document('a').set({'kind': 'x'});
      await collection.document('b').set({'kind': 'y'});
      final events = StreamIterator(
        collection.where('kind', isEqualTo: 'x').limit(5).stream,
      );
      expect(_ids(await _next(events, (l) => l.isNotEmpty)), ['a']);
      await collection.document('c').set({'kind': 'x'});
      expect(
        _ids(await _next(events, (l) => l.length == 2)),
        unorderedEquals(['a', 'c']),
      );
      await events.cancel();
    });

    test('emits only matching documents', () async {
      final collection = firestore.collection('q_where');
      await collection.document('a').set({'kind': 'x'});
      await collection.document('b').set({'kind': 'y'});
      final events = StreamIterator(
        collection.where('kind', isEqualTo: 'x').stream,
      );
      expect(_ids(await _next(events, (l) => l.isNotEmpty)), ['a']);
      await collection.document('c').set({'kind': 'y'});
      await collection.document('d').set({'kind': 'x'});
      final documents = await _next(events, (l) => l.length == 2);
      expect(_ids(documents), unorderedEquals(['a', 'd']));
      await events.cancel();
    });

    test('emits the new value of a modified document', () async {
      final collection = firestore.collection('q_modify');
      await collection.document('a').set({'kind': 'x', 'value': 1});
      final events = StreamIterator(
        collection.where('kind', isEqualTo: 'x').stream,
      );
      await _next(events, (l) => l.length == 1);
      await collection.document('a').update({'value': 2});
      final documents = await _next(events, (l) => l.single['value'] == 2);
      expect(_ids(documents), ['a']);
      await events.cancel();
    });

    test('drops a removed document', () async {
      final collection = firestore.collection('q_remove');
      await collection.document('a').set({'kind': 'x'});
      await collection.document('b').set({'kind': 'x'});
      final events = StreamIterator(
        collection.where('kind', isEqualTo: 'x').stream,
      );
      await _next(events, (l) => l.length == 2);
      await collection.document('a').delete();
      expect(_ids(await _next(events, (l) => l.length == 1)), ['b']);
      await collection.document('b').delete();
      expect(await _next(events, (l) => l.isEmpty), isEmpty);
      await events.cancel();
    });

    test(
      'drops a document that no longer matches and adds one that does',
      () async {
        final collection = firestore.collection('q_move');
        await collection.document('a').set({'kind': 'x'});
        await collection.document('b').set({'kind': 'y'});
        final events = StreamIterator(
          collection.where('kind', isEqualTo: 'x').stream,
        );
        expect(_ids(await _next(events, (l) => l.isNotEmpty)), ['a']);
        await collection.document('b').update({'kind': 'x'});
        await _next(events, (l) => l.length == 2);
        await collection.document('a').update({'kind': 'y'});
        expect(_ids(await _next(events, (l) => l.length == 1)), ['b']);
        await events.cancel();
      },
    );

    test('a limited result is exactly the new top entries', () async {
      final collection = firestore.collection('q_limit_top');
      await collection.document('a').set({'rank': 10});
      await collection.document('b').set({'rank': 20});
      await collection.document('c').set({'rank': 30});
      final events = StreamIterator(collection.orderBy('rank').limit(2).stream);
      expect(_ids(await _next(events, (l) => l.length == 2)), ['a', 'b']);
      await collection.document('d').set({'rank': 5});
      expect(
        _ids(await _next(events, (l) => l.length == 2 && l[0].id == 'd')),
        ['d', 'a'],
      );
      await collection.document('d').delete();
      expect(
        _ids(await _next(events, (l) => l.length == 2 && l[0].id == 'a')),
        ['a', 'b'],
      );
      await events.cancel();
    });

    test('emits documents in ascending order', () async {
      final collection = firestore.collection('q_asc');
      final events = StreamIterator(collection.orderBy('rank').stream);
      for (final rank in [3, 1, 2]) {
        await collection.document('d$rank').set({'rank': rank});
      }
      expect(_ids(await _next(events, (l) => l.length == 3)), [
        'd1',
        'd2',
        'd3',
      ]);
      await events.cancel();
    });

    test('emits documents in descending order', () async {
      final collection = firestore.collection('q_desc');
      final events = StreamIterator(
        collection.orderBy('rank', descending: true).stream,
      );
      for (final rank in [2, 3, 1]) {
        await collection.document('d$rank').set({'rank': rank});
      }
      expect(_ids(await _next(events, (l) => l.length == 3)), [
        'd3',
        'd2',
        'd1',
      ]);
      await events.cancel();
    });

    test('re-sorts a document whose sort value changes', () async {
      final collection = firestore.collection('q_resort');
      await collection.document('a').set({'rank': 1});
      await collection.document('b').set({'rank': 2});
      await collection.document('c').set({'rank': 3});
      final events = StreamIterator(collection.orderBy('rank').stream);
      expect(_ids(await _next(events, (l) => l.length == 3)), ['a', 'b', 'c']);
      await collection.document('a').update({'rank': 4});
      expect(_ids(await _next(events, (l) => l.last.id == 'a')), [
        'b',
        'c',
        'a',
      ]);
      await events.cancel();
    });

    test('orders mixed number types and strings', () async {
      final collection = firestore.collection('q_order_types');
      final events = StreamIterator(collection.orderBy('v').stream);
      await collection.document('s').set({'v': 'text'});
      await collection.document('f').set({'v': 1.5});
      await collection.document('i').set({'v': 2});
      await collection.document('i0').set({'v': 1});
      expect(_ids(await _next(events, (l) => l.length == 4)), [
        'i0',
        'f',
        'i',
        's',
      ]);
      await events.cancel();
    });

    test('a late subscriber gets the current result', () async {
      final collection = firestore.collection('q_late');
      await collection.document('a').set({'rank': 1});
      await collection.document('b').set({'rank': 2});
      final first = StreamIterator(collection.orderBy('rank').stream);
      await _next(first, (l) => l.length == 2);
      await collection.document('c').set({'rank': 3});
      await _next(first, (l) => l.length == 3);
      final second = StreamIterator(collection.orderBy('rank').stream);
      expect(_ids(await _next(second, (l) => l.isNotEmpty)), ['a', 'b', 'c']);
      await first.cancel();
      await second.cancel();
    });

    test('different queries on one collection stay separate', () async {
      final collection = firestore.collection('q_separate');
      await collection.document('a').set({'kind': 'x'});
      await collection.document('b').set({'kind': 'y'});
      final xs = StreamIterator(
        collection.where('kind', isEqualTo: 'x').stream,
      );
      final ys = StreamIterator(
        collection.where('kind', isEqualTo: 'y').stream,
      );
      expect(_ids(await _next(xs, (l) => l.isNotEmpty)), ['a']);
      expect(_ids(await _next(ys, (l) => l.isNotEmpty)), ['b']);
      await collection.document('c').set({'kind': 'x'});
      expect(
        _ids(await _next(xs, (l) => l.length == 2)),
        unorderedEquals(['a', 'c']),
      );
      await collection.document('d').set({'kind': 'y'});
      expect(
        _ids(await _next(ys, (l) => l.length == 2)),
        unorderedEquals(['b', 'd']),
      );
      await xs.cancel();
      await ys.cancel();
    });

    test(
      'does not disturb a collection stream on the same collection',
      () async {
        final collection = firestore.collection('q_coexist');
        await collection.document('a').set({'kind': 'x'});
        await collection.document('b').set({'kind': 'y'});
        final all = StreamIterator(collection.stream);
        final xs = StreamIterator(
          collection.where('kind', isEqualTo: 'x').stream,
        );
        expect(
          _ids(await _next(all, (l) => l.length == 2)),
          unorderedEquals(['a', 'b']),
        );
        expect(_ids(await _next(xs, (l) => l.isNotEmpty)), ['a']);
        await collection.document('c').set({'kind': 'y'});
        expect(
          _ids(await _next(all, (l) => l.length == 3)),
          unorderedEquals(['a', 'b', 'c']),
        );
        await xs.cancel();
        await all.cancel();
      },
    );

    test(
      'a running stream is not changed by later changes to the query',
      () async {
        final collection = firestore.collection('q_snapshot');
        await collection.document('a').set({'rank': 1});
        await collection.document('b').set({'rank': 2});
        final query = collection.orderBy('rank');
        final events = StreamIterator(query.stream);
        await _next(events, (l) => l.length == 2);
        query.limit(1);
        await collection.document('c').set({'rank': 3});
        expect(_ids(await _next(events, (l) => l.length == 3)), [
          'a',
          'b',
          'c',
        ]);
        await events.cancel();
      },
    );
  });

  group('Dropped connection', () {
    late SeverableProxy proxy;
    late Firestore proxied;

    setUp(() async {
      proxy = await SeverableProxy.start(
        firestoreEmulator.host,
        firestoreEmulator.port,
      );
      proxied = Firestore(
        projectId,
        emulator: Emulator('127.0.0.1', proxy.port),
      );
    });

    tearDown(() async {
      proxied.close();
      await proxy.close();
    });

    test('query stream resumes after the connection is cut', () async {
      final collection = firestore.collection('q_reconnect');
      await collection.document('a').set({'kind': 'x'});
      final events = StreamIterator(
        proxied.collection('q_reconnect').where('kind', isEqualTo: 'x').stream,
      );
      await _next(events, (l) => l.length == 1);
      expect(proxy.openConnections, greaterThan(0));
      proxy.severConnections();
      await collection.document('b').set({'kind': 'x'});
      await collection.document('c').set({'kind': 'y'});
      final documents = await _next(events, (l) => l.length == 2);
      expect(_ids(documents), unorderedEquals(['a', 'b']));
      await events.cancel();
    });
  });
}
