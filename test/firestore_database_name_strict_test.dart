import 'package:firedart/firedart.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import 'strict_database_server.dart';

const _timeout = Duration(seconds: 10);

/// The emulator accepts any database name and ignores the resource prefix
/// header, so these tests run against [StrictDatabaseServer], which enforces
/// the production rules (see its documentation).
void main() {
  for (final databaseId in ['my-db', '(default)']) {
    group('database $databaseId against a strict server', () {
      late StrictDatabaseServer service;
      late Server server;
      late Firestore firestore;

      setUp(() async {
        service = StrictDatabaseServer();
        server = Server.create(services: [service]);
        await server.serve(address: '127.0.0.1', port: 0);
        firestore = Firestore(
          'demo-firedart',
          databaseId: databaseId,
          emulator: Emulator('127.0.0.1', server.port!),
        );
      });

      tearDown(() async {
        firestore.close();
        await server.shutdown();
      });

      test('get, set, update, add, delete', () async {
        final doc = firestore.document('c/d');
        expect((await doc.get().timeout(_timeout))['field'], 'value');
        await doc.set({'a': 1}).timeout(_timeout);
        await doc.update({'a': 2}).timeout(_timeout);
        await firestore.collection('c').add({'a': 3}).timeout(_timeout);
        await doc.delete().timeout(_timeout);
      });

      test('collection get and query get', () async {
        expect(
          await firestore.collection('c').get().timeout(_timeout),
          isNotEmpty,
        );
        expect(
          await firestore
              .collection('c')
              .where('a', isEqualTo: 1)
              .orderBy('a')
              .limit(1)
              .get()
              .timeout(_timeout),
          isNotEmpty,
        );
      });

      test('batch commit and transaction', () async {
        await firestore
            .batch()
            .set(firestore.document('c/a'), {'a': 1})
            .delete(firestore.document('c/b'))
            .commit()
            .timeout(_timeout);
        await firestore
            .runTransaction((txn) async {
              await txn.get(firestore.document('c/a'));
              txn.set(firestore.document('c/a'), {'a': 2});
            })
            .timeout(_timeout);
        await expectLater(
          firestore.runTransaction((txn) async {
            await txn.get(firestore.document('c/a'));
            throw StateError('rollback');
          }),
          throwsStateError,
        );
      });

      test('document, collection and query streams', () async {
        expect(
          (await firestore
              .document('c/d')
              .stream
              .firstWhere((d) => d != null)
              .timeout(_timeout))!['field'],
          'value',
        );
        expect(
          await firestore
              .collection('c')
              .stream
              .firstWhere((l) => l.isNotEmpty)
              .timeout(_timeout),
          isNotEmpty,
        );
        expect(
          await firestore
              .collection('c')
              .where('a', isEqualTo: 1)
              .stream
              .firstWhere((l) => l.isNotEmpty)
              .timeout(_timeout),
          isNotEmpty,
        );
      });

      test('every request names the configured database', () async {
        await firestore.document('c/d').get().timeout(_timeout);
        await firestore.collection('c').get().timeout(_timeout);
        await firestore.collection('c').orderBy('a').get().timeout(_timeout);
        await firestore.document('c/d').set({'a': 1}).timeout(_timeout);
        await firestore
            .runTransaction((txn) async {
              await txn.get(firestore.document('c/d'));
            })
            .timeout(_timeout);

        final methods = service.accepted.map((r) => r.$1).toSet();
        expect(
          methods,
          containsAll([
            'getDocument',
            'listDocuments',
            'runQuery',
            'commit',
            'beginTransaction',
          ]),
        );
        expect(service.accepted.map((r) => r.$2).toSet(), {
          'projects/demo-firedart/databases/$databaseId',
        });
      });
    });
  }
}
