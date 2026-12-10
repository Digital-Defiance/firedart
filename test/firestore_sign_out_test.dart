import 'package:firedart/firedart.dart';
import 'package:firedart/firestore/token_authenticator.dart';
import 'package:test/test.dart';
import 'emulator_config.dart';
import 'severable_proxy.dart';

const _timeout = Duration(seconds: 10);

void main() {
  late Firestore seeder;

  setUp(() async {
    await clearFirestore();
    await clearAuth();
    seeder = Firestore(projectId, emulator: firestoreEmulator);
    await seeder.document('public/doc').set({'value': 1});
  });

  tearDown(() => seeder.close());

  test('requests keep working after signOut (#102)', () async {
    final auth = FirebaseAuth(apiKey, VolatileStore(), emulator: authEmulator);
    final firestore = Firestore(
      projectId,
      authenticator: TokenAuthenticator.from(auth)!.authenticate,
      emulator: firestoreEmulator,
    );
    addTearDown(() {
      firestore.close();
      auth.close();
    });

    await auth.signUp(email, password);
    expect((await firestore.document('public/doc').get())['value'], 1);

    auth.signOut();
    expect(auth.isSignedIn, false);
    expect((await firestore.document('public/doc').get())['value'], 1);
    expect((await firestore.collection('public').get()).map((d) => d.id), [
      'doc',
    ]);
    final streamed = await firestore
        .document('public/doc')
        .stream
        .firstWhere((d) => d != null)
        .timeout(_timeout);
    expect(streamed!['value'], 1);
  });

  test('keeps using the emulator after a failed call (#102)', () async {
    // Reserve a port, then close it so the first call is refused (UNAVAILABLE).
    final probe = await SeverableProxy.start(
      firestoreEmulator.host,
      firestoreEmulator.port,
    );
    final port = probe.port;
    await probe.close();
    final firestore = Firestore(
      projectId,
      emulator: Emulator('127.0.0.1', port),
    );
    addTearDown(firestore.close);

    await expectLater(
      firestore.document('public/doc').get().timeout(_timeout),
      throwsA(isA<GrpcError>()),
    );

    final proxy = await SeverableProxy.start(
      firestoreEmulator.host,
      firestoreEmulator.port,
      listenPort: port,
    );
    addTearDown(proxy.close);
    final document = await firestore
        .document('public/doc')
        .get()
        .timeout(_timeout);
    expect(document['value'], 1);
  });
}
