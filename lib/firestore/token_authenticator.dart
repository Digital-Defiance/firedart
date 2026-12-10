import '../firedart.dart';

class TokenAuthenticator {
  final FirebaseAuth auth;

  TokenAuthenticator._internal(this.auth);

  static TokenAuthenticator? from(FirebaseAuth? auth) =>
      auth != null ? TokenAuthenticator._internal(auth) : null;

  Future<void> authenticate(Map<String, String> metadata, String uri) async {
    // Without a signed-in user, send the request unauthenticated and let the
    // Firestore security rules decide.
    if (!auth.isSignedIn) return;
    var idToken = await auth.tokenProvider.idToken;
    metadata['authorization'] = 'Bearer $idToken';
  }
}
