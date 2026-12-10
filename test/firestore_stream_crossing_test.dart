import 'dart:async';
import 'package:firedart/firedart.dart';
import 'package:test/test.dart';
import 'emulator_config.dart';

const _timeout = Duration(seconds: 10);

/// Collects every event of [stream] so tests can assert on all of them.
class _Recorder {
  final events = <List<Document>>[];
  late final StreamSubscription<List<Document>> _subscription;
  Completer<void>? _waiting;
  bool Function(List<Document>)? _condition;

  _Recorder(Stream<List<Document>> stream) {
    _subscription = stream.listen((documents) {
      events.add(documents);
      if (_condition?.call(documents) ?? false) {
        _waiting!.complete();
        _waiting = null;
        _condition = null;
      }
    });
  }

  /// Completes when an event matching [condition] arrives.
  Future<void> until(bool Function(List<Document>) condition) {
    if (events.any(condition)) return Future.value();
    _condition = condition;
    _waiting = Completer<void>();
    return _waiting!.future.timeout(_timeout);
  }

  Future<void> cancel() => _subscription.cancel();

  Set<String> get seenPaths => {
    for (final event in events)
      for (final document in event) document.path,
  };
}

void main() {
  late Firestore firestore;

  setUp(() async {
    await clearFirestore();
    firestore = Firestore(projectId, emulator: firestoreEmulator);
    await firestore.document('books/b1').set({'title': 'one'});
    await firestore.document('books/b2').set({'title': 'two'});
  });

  tearDown(() => firestore.close());

  Future<void> expectIsolated(
    Map<String, _Recorder> recorders,
    List<String> openOrder,
  ) async {
    // Write to every collection, then wait until each stream saw its own write.
    for (final path in openOrder) {
      await firestore.collection(path).document('w').set({'v': path});
    }
    for (final path in openOrder) {
      await recorders[path]!.until((l) => l.any((d) => d.path == '/$path/w'));
    }
    for (final path in openOrder) {
      for (final seen in recorders[path]!.seenPaths) {
        expect(
          seen,
          startsWith('/$path/'),
          reason: 'stream of $path received $seen',
        );
        expect(
          seen.substring(path.length + 2),
          isNot(contains('/')),
          reason: 'stream of $path received $seen',
        );
      }
    }
  }

  Future<void> seed() async {
    await firestore.document('books/b1/pages/p1').set({'n': 1});
    await firestore.document('books/b1/pages/p2').set({'n': 2});
    await firestore.document('books/b2/pages/q1').set({'n': 3});
  }

  const books = 'books';
  const pages1 = 'books/b1/pages';
  const pages2 = 'books/b2/pages';

  group('Streams on different collections', () {
    for (final order in [
      [books, pages1, pages2],
      [pages2, pages1, books],
    ]) {
      test('stay separate when opened in order ${order.join(', ')}', () async {
        await seed();
        final recorders = <String, _Recorder>{};
        for (final path in order) {
          recorders[path] = _Recorder(firestore.collection(path).stream);
        }
        await expectIsolated(recorders, order);
        for (final recorder in recorders.values) {
          await recorder.cancel();
        }
      });
    }

    test(
      'stay separate after the first stream is cancelled and reopened',
      () async {
        await seed();
        final recorders = <String, _Recorder>{};
        final first = _Recorder(firestore.collection(books).stream);
        recorders[pages1] = _Recorder(firestore.collection(pages1).stream);
        recorders[pages2] = _Recorder(firestore.collection(pages2).stream);
        await first.cancel();
        recorders[books] = _Recorder(firestore.collection(books).stream);
        await expectIsolated(recorders, [books, pages1, pages2]);
        for (final recorder in recorders.values) {
          await recorder.cancel();
        }
      },
    );

    test('stay separate when opened at the same moment', () async {
      await seed();
      final recorders = {
        for (final path in [books, pages1, pages2])
          path: _Recorder(firestore.collection(path).stream),
      };
      await Future.wait([
        for (final path in [books, pages1, pages2])
          firestore.collection(path).document('w').set({'v': path}),
      ]);
      await expectIsolated(recorders, [books, pages1, pages2]);
      for (final recorder in recorders.values) {
        await recorder.cancel();
      }
    });

    test('stay separate when two listeners share a path', () async {
      await seed();
      final recorders = <String, _Recorder>{};
      final duplicate = _Recorder(firestore.collection(pages1).stream);
      recorders[pages1] = _Recorder(firestore.collection(pages1).stream);
      recorders[pages2] = _Recorder(firestore.collection(pages2).stream);
      recorders[books] = _Recorder(firestore.collection(books).stream);
      await expectIsolated(recorders, [books, pages1, pages2]);
      await duplicate.until((l) => l.any((d) => d.path == '/$pages1/w'));
      expect(duplicate.seenPaths.every((p) => p.startsWith('/$pages1/')), true);
      await duplicate.cancel();
      for (final recorder in recorders.values) {
        await recorder.cancel();
      }
    });

    test(
      'a document stream does not receive documents of its subcollection',
      () async {
        await seed();
        final events = <Document?>[];
        final done = Completer<void>();
        final subscription = firestore.document('books/b1').stream.listen((d) {
          events.add(d);
          if (d != null && d['title'] == 'changed') done.complete();
        });
        final pages = _Recorder(firestore.collection(pages1).stream);
        await firestore.document('books/b1/pages/p3').set({'n': 4});
        await pages.until((l) => l.any((d) => d.id == 'p3'));
        await firestore.document('books/b1').update({'title': 'changed'});
        await done.future.timeout(_timeout);
        expect(events.whereType<Document>().map((d) => d.path).toSet(), {
          '/books/b1',
        });
        await subscription.cancel();
        await pages.cancel();
      },
    );
  });
}
