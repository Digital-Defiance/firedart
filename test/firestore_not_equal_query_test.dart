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

List<String> _ids(List<Document> documents) =>
    documents.map((d) => d.id).toList()..sort();

void main() {
  late Firestore firestore;
  late CollectionReference collection;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
    collection = firestore.collection('not_equal');
    await collection.document('a').set({'kind': 'x'});
    await collection.document('b').set({'kind': 'y'});
    await collection.document('c').set({'kind': 'z'});
    await collection.document('d').set({'other': 1});
  });

  tearDown(() => firestore.close());

  group('Not-equal queries (#49)', () {
    test(
      'isNotEqualTo excludes matching and documents without the field',
      () async {
        final result = await collection.where('kind', isNotEqualTo: 'x').get();
        expect(_ids(result), ['b', 'c']);
      },
    );

    test('isNotEqualTo works on a QueryReference', () async {
      final result =
          await collection
              .where('kind', isNotEqualTo: 'x')
              .orderBy('kind')
              .limit(1)
              .get();
      expect(_ids(result), ['b']);
    });

    test('notIn excludes all listed values', () async {
      final result = await collection.where('kind', notIn: ['x', 'y']).get();
      expect(_ids(result), ['c']);
    });

    test('stream follows documents entering and leaving the result', () async {
      final events = StreamIterator(
        collection.where('kind', isNotEqualTo: 'x').stream,
      );
      expect(_ids(await _next(events, (l) => l.length == 2)), ['b', 'c']);
      await collection.document('a').update({'kind': 'w'});
      expect(_ids(await _next(events, (l) => l.length == 3)), ['a', 'b', 'c']);
      await collection.document('b').update({'kind': 'x'});
      expect(_ids(await _next(events, (l) => l.length == 2)), ['a', 'c']);
      await events.cancel();
    });

    test('stream with notIn follows changes', () async {
      final events = StreamIterator(
        collection.where('kind', notIn: ['x', 'y']).stream,
      );
      expect(_ids(await _next(events, (l) => l.isNotEmpty)), ['c']);
      await collection.document('a').update({'kind': 'q'});
      expect(_ids(await _next(events, (l) => l.length == 2)), ['a', 'c']);
      await events.cancel();
    });
  });
}
