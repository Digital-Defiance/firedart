import 'package:firedart/firedart.dart';
import 'package:test/test.dart';
import 'emulator_config.dart';

const _timeout = Duration(seconds: 10);

/// Initializes the singletons the way an app does. They are static, so this
/// file is their only user.
void main() {
  late Firestore seeder;

  setUpAll(() {
    FirebaseAuth.initialize(apiKey, VolatileStore(), emulator: authEmulator);
    Firestore.initialize(projectId, emulator: firestoreEmulator);
  });

  setUp(() async {
    await clearFirestore();
    // Writes are not under test; a separate unauthenticated client seeds data.
    seeder = Firestore(projectId, emulator: firestoreEmulator);
    await seeder.document('public/doc').set({'value': 1});
    await seeder.document('public/other').set({'value': 2});
  });

  tearDown(() => seeder.close());

  group('Not signed in', () {
    test('document get works', () async {
      expect(FirebaseAuth.instance.isSignedIn, false);
      final document = await Firestore.instance.document('public/doc').get();
      expect(document['value'], 1);
    });

    test('collection get works', () async {
      final documents = await Firestore.instance.collection('public').get();
      expect(documents.map((d) => d.id), unorderedEquals(['doc', 'other']));
    });

    test('document stream works', () async {
      final document = await Firestore.instance
          .document('public/doc')
          .stream
          .firstWhere((d) => d != null)
          .timeout(_timeout);
      expect(document!['value'], 1);
    });

    test('collection stream works', () async {
      final documents = await Firestore.instance
          .collection('public')
          .stream
          .firstWhere((l) => l.length == 2)
          .timeout(_timeout);
      expect(documents.map((d) => d.id), unorderedEquals(['doc', 'other']));
    });
  });

  group('Signed in', () {
    setUp(() async {
      await clearAuth();
      await FirebaseAuth.instance.signUp(email, password);
    });

    tearDown(() => FirebaseAuth.instance.signOut());

    test('requests succeed', () async {
      expect(FirebaseAuth.instance.isSignedIn, true);
      final document = await Firestore.instance.document('public/doc').get();
      expect(document['value'], 1);
    });
  });
}
