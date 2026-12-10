import 'package:firedart/auth/exceptions.dart';
import 'package:firedart/firedart.dart';
import 'package:test/test.dart';

import 'emulator_config.dart';

Future main() async {
  late TokenStore tokenStore;
  late FirebaseAuth auth;

  setUp(() async {
    await clearAuth();
    // Create the test account on a throwaway instance so that `auth`
    // starts signed out.
    await FirebaseAuth(
      apiKey,
      VolatileStore(),
      emulator: authEmulator,
    ).signUp(email, password);
    tokenStore = VolatileStore();
    auth = FirebaseAuth(apiKey, tokenStore, emulator: authEmulator);
  });

  tearDown(() => auth.close());

  test('Sign Up', () async {
    var user = await auth.signUp('new@example.com', 'new-password');
    expect(auth.isSignedIn, true);
    expect(user.email, 'new@example.com');
    expect(user.id, auth.userId);
  });

  test('Sign In', () async {
    expect(auth.isSignedIn, false);
    await auth.signIn(email, password);
    expect(auth.isSignedIn, true);
    auth.signOut();
    expect(auth.isSignedIn, false);
  });

  test('Sign In with Custom Token', () async {
    final customToken = createCustomToken('test');
    expect(auth.isSignedIn, false);
    await auth.signInWithCustomToken(customToken);
    expect(auth.isSignedIn, true);
    auth.signOut();
    expect(auth.isSignedIn, false);
  });

  test('User id after custom token sign-in', () async {
    await auth.signInWithCustomToken(createCustomToken('test'));
    expect(auth.userId, 'test');
  });

  test('Sign In Anonymously', () async {
    expect(auth.isSignedIn, false);
    await auth.signInAnonymously();
    expect(auth.isSignedIn, true);
    await auth.deleteAccount();
    expect(auth.isSignedIn, false);
  });

  test('Fail sign-in on invalid email', () async {
    await expectLater(
      auth.signIn('bademail.com', 'bad_pass'),
      throwsA(isA<AuthException>()),
    );
  });

  test('Fail sign-in on email not found', () async {
    await expectLater(
      auth.signIn('bad@email.com', 'bad_pass'),
      throwsA(isA<AuthException>()),
    );
  });

  test('Fail sign-in on bad password', () async {
    await expectLater(
      auth.signIn(email, 'bad_pass'),
      throwsA(isA<AuthException>()),
    );
  });

  test('Fail to get user while logged out', () async {
    await expectLater(auth.getUser(), throwsA(isA<SignedOutException>()));
  });

  test('Get user on signin', () async {
    var user = await auth.signIn(email, password);
    expect(user.email, email);
  });

  test('Get user id', () async {
    await auth.signIn(email, password);
    expect(auth.userId, isNotEmpty);
  });

  test('Get anonymous user id', () async {
    await auth.signInAnonymously();
    expect(auth.userId, isNotEmpty);
    await auth.deleteAccount();
  });

  test('Get user', () async {
    await auth.signIn(email, password);
    var user = await auth.getUser();
    expect(user.email, email);
  });

  test('Update profile', () async {
    await auth.signIn(email, password);
    await auth.updateProfile(displayName: 'Test User');
    var user = await auth.getUser();
    expect(user.displayName, 'Test User');
  });

  test('Change password', () async {
    await auth.signIn(email, password);
    await auth.changePassword('changed-password');
    auth.signOut();
    await expectLater(
      auth.signIn(email, password),
      throwsA(isA<AuthException>()),
    );
    await auth.signIn(email, 'changed-password');
    expect(auth.isSignedIn, true);
  });

  test('Refresh token when expired', () async {
    await auth.signIn(email, password);
    tokenStore.expireToken();
    var user = await auth.getUser();
    expect(user.email, isNotEmpty);
    expect(auth.isSignedIn, true);
  });

  test('Sign out on bad refresh token', () async {
    await auth.signIn(email, password);
    tokenStore.setToken('user_id', 'bad_token', 'bad_token', 0);
    await expectLater(auth.getUser(), throwsA(isA<AuthException>()));
    expect(auth.isSignedIn, false);
  });

  test('Emit signedIn events', () async {
    var stream = auth.signInState;
    var expect = expectLater(
      stream,
      emitsInOrder([
        (isSignedIn) => isSignedIn == true,
        (isSignedIn) => isSignedIn == false,
      ]),
    );
    await auth.signIn(email, password);
    auth.signOut();
    await expect;
  });

  // #75
  test(
    'emailVerified is false for new accounts and true once verified',
    () async {
      final signedUp = await auth.signUp('verify@example.com', 'new-password');
      expect(signedUp.emailVerified, isFalse);
      expect((await auth.getUser()).emailVerified, isFalse);

      await auth.requestEmailVerification();
      await verifyEmailOnEmulator('verify@example.com');

      expect((await auth.getUser()).emailVerified, isTrue);
      auth.signOut();
      expect(
        (await auth.signIn('verify@example.com', 'new-password')).emailVerified,
        isTrue,
      );
    },
  );

  // #132
  test('authStateChanges emits the current state first when listened to',
      () async {
    final signedOut = await auth.authStateChanges.first.timeout(
      Duration(seconds: 5),
    );
    expect(signedOut, isFalse);

    await auth.signIn(email, password);
    final signedIn = await auth.authStateChanges.first.timeout(
      Duration(seconds: 5),
    );
    expect(signedIn, isTrue);
  });

  test('authStateChanges reports a sign-in made right after listening',
      () async {
    final events = auth.authStateChanges
        .take(2)
        .toList()
        .timeout(Duration(seconds: 5));
    await auth.signIn(email, password);
    expect(await events, [false, true]);
  });

  test('authStateChanges supports several simultaneous listeners', () async {
    final first = auth.authStateChanges
        .take(3)
        .toList()
        .timeout(Duration(seconds: 5));
    final second = auth.authStateChanges
        .take(3)
        .toList()
        .timeout(Duration(seconds: 5));
    await auth.signIn(email, password);
    auth.signOut();
    expect(await first, [false, true, false]);
    expect(await second, [false, true, false]);
  });

  test('signInState does not emit the current state on listen', () async {
    final events = auth.signInState
        .take(2)
        .toList()
        .timeout(Duration(seconds: 5));
    await auth.signIn(email, password);
    auth.signOut();
    expect(await events, [true, false]);
  });

  // #73: events must be real bools, never null.
  test('signInState emits false (not null) when signing out', () async {
    final events = auth.signInState
        .take(2)
        .toList()
        .timeout(Duration(seconds: 5));
    await auth.signIn(email, password);
    auth.signOut();
    final received = await events;
    expect(received, [true, false]);
  });

  test('signInState emits false when a bad refresh token signs out', () async {
    final events = auth.signInState
        .take(2)
        .toList()
        .timeout(Duration(seconds: 5));
    await auth.signIn(email, password);
    tokenStore.setToken('user_id', 'bad_token', 'bad_token', 0);
    await expectLater(auth.getUser(), throwsA(isA<AuthException>()));
    expect(await events, [true, false]);
  });
}
