import '../firedart.dart';

/// Authenticates requests with the id token of the signed-in [FirebaseAuth] user.
class TokenAuthenticator {
  /// The source of the id token.
  final FirebaseAuth auth;

  TokenAuthenticator._internal(this.auth);

  /// Returns an authenticator for [auth], or null if [auth] is null.
  static TokenAuthenticator? from(FirebaseAuth? auth) =>
      auth != null ? TokenAuthenticator._internal(auth) : null;

  /// Adds the id token to [metadata]; does nothing when signed out.
  Future<void> authenticate(Map<String, String> metadata, String uri) async {
    // Without a signed-in user, send the request unauthenticated and let the
    // Firestore security rules decide.
    if (!auth.isSignedIn) return;
    var idToken = await auth.tokenProvider.idToken;
    metadata['authorization'] = 'Bearer $idToken';
  }
}
