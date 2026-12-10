import 'package:firedart/auth/auth_gateway.dart';
import 'package:firedart/auth/client.dart';
import 'package:firedart/auth/token_provider.dart';
import 'package:firedart/auth/token_store.dart';
import 'package:firedart/auth/user_gateway.dart';
import 'package:firedart/emulator.dart';
import 'package:http/http.dart' as http;

/// Firebase Authentication with email/password, anonymous and custom token
/// sign-in, token refresh and basic account management.
///
/// Call [FirebaseAuth.initialize] once and use [FirebaseAuth.instance], or
/// create separate instances with the constructor.
class FirebaseAuth {
  /* Singleton interface */
  static FirebaseAuth? _instance;

  /// Creates the singleton [FirebaseAuth] instance.
  ///
  /// [apiKey] is the Web API key of the Firebase project. [tokenStore] keeps the
  /// tokens of the signed-in user, for example a [VolatileStore]. Pass [httpClient]
  /// to replace the default HTTP client, and [emulator] to use the Firebase Auth
  /// emulator. Throws an [Exception] if it was already initialized.
  static FirebaseAuth initialize(
    String apiKey,
    TokenStore tokenStore, {
    http.Client? httpClient,
    Emulator? emulator,
  }) {
    if (initialized) {
      throw Exception('FirebaseAuth instance was already initialized');
    }
    _instance = FirebaseAuth(
      apiKey,
      tokenStore,
      httpClient: httpClient,
      emulator: emulator,
    );
    return _instance!;
  }

  /// Whether [initialize] has been called.
  static bool get initialized => _instance != null;

  /// The singleton created by [initialize]. Throws an [Exception] if
  /// [initialize] has not been called.
  static FirebaseAuth get instance {
    if (!initialized) {
      throw Exception(
        "FirebaseAuth hasn't been initialized. Please call FirebaseAuth.initialize() before using it.",
      );
    }
    return _instance!;
  }

  /* Instance interface */
  /// The Web API key of the Firebase project.
  final String apiKey;

  /// The HTTP client used for all requests; closed by [close].
  http.Client httpClient;
  /// Manages the tokens of the signed-in user. Used by Firestore to authenticate
  /// requests.
  late TokenProvider tokenProvider;

  late AuthGateway _authGateway;
  late UserGateway _userGateway;

  /// Creates a [FirebaseAuth] instance.
  ///
  /// Most apps should call [FirebaseAuth.initialize] once and use
  /// [FirebaseAuth.instance]. This constructor is public for the cases the
  /// singleton cannot cover: several independent sign-ins (each with its own
  /// [TokenStore]), and tests or emulators with their own settings.
  FirebaseAuth(
    this.apiKey,
    TokenStore tokenStore, {
    http.Client? httpClient,
    Emulator? emulator,
  }) : assert(apiKey.isNotEmpty),
       httpClient = httpClient ?? http.Client() {
    var keyClient = KeyClient(this.httpClient, apiKey);
    tokenProvider = TokenProvider(keyClient, tokenStore, emulator: emulator);
    _authGateway = AuthGateway(keyClient, tokenProvider, emulator: emulator);
    _userGateway = UserGateway(keyClient, tokenProvider, emulator: emulator);
  }

  /// Whether a user is currently signed in.
  bool get isSignedIn => tokenProvider.isSignedIn;

  /// Emits `true` on every sign-in and `false` on every sign-out (including a
  /// sign-out caused by a rejected refresh token). It does not emit the current
  /// state when listened to; use [authStateChanges] for that.
  ///
  /// This is a single-subscription stream: events fired while nobody listens
  /// are buffered for the first listener.
  Stream<bool> get signInState => tokenProvider.signInState;

  /// Like [signInState], but emits the current sign-in state to each new
  /// listener first (like the official SDKs' auth state listenables), and is a
  /// broadcast stream, so it can have several listeners (#132).
  Stream<bool> get authStateChanges => tokenProvider.authStateChanges;

  /// The id of the signed-in user. Throws an [Exception] if signed out.
  String get userId {
    if (!isSignedIn) throw Exception('User signed out');
    return tokenProvider.userId!;
  }

  /// Creates an account with [email] and [password] and signs in.
  ///
  /// Throws an [AuthException] if the request is rejected, for example when the
  /// email is already in use.
  Future<User> signUp(String email, String password) =>
      _authGateway.signUp(email, password);

  /// Signs in with [email] and [password].
  ///
  /// Throws an [AuthException] if the credentials are rejected.
  Future<User> signIn(String email, String password) =>
      _authGateway.signIn(email, password);

  /// Signs in with a custom [token] created by your backend.
  ///
  /// Throws an [AuthException] if the token is rejected.
  Future<void> signInWithCustomToken(String token) =>
      _authGateway.signInWithCustomToken(token);

  /// Creates an anonymous account and signs in.
  Future<User> signInAnonymously() => _authGateway.signInAnonymously();

  /// Signs out and clears the stored tokens. [signInState] emits `false`.
  void signOut() => tokenProvider.signOut();

  /// Closes the HTTP client. The instance cannot be used afterwards.
  void close() => httpClient.close();

  /// Sends a password reset email to [email].
  ///
  /// Throws an [AuthException] if the request is rejected.
  Future<void> resetPassword(String email) => _authGateway.resetPassword(email);

  /// Sends a verification email to the signed-in user, localized to [langCode]
  /// if given.
  ///
  /// Throws a [SignedOutException] if nobody is signed in.
  Future<void> requestEmailVerification({String? langCode}) =>
      _userGateway.requestEmailVerification(langCode: langCode);

  /// Changes the password of the signed-in user to [password].
  ///
  /// Throws a [SignedOutException] if nobody is signed in.
  Future<void> changePassword(String password) =>
      _userGateway.changePassword(password);

  /// Fetches the profile of the signed-in user from the server.
  ///
  /// Throws a [SignedOutException] if nobody is signed in.
  Future<User> getUser() => _userGateway.getUser();

  /// Updates the [displayName] and/or [photoUrl] of the signed-in user. At least
  /// one of them must be given.
  ///
  /// Throws a [SignedOutException] if nobody is signed in.
  Future<void> updateProfile({String? displayName, String? photoUrl}) =>
      _userGateway.updateProfile(displayName, photoUrl);

  /// Deletes the account of the signed-in user and signs out.
  ///
  /// Throws a [SignedOutException] if nobody is signed in.
  Future<void> deleteAccount() async {
    await _userGateway.deleteAccount();
    signOut();
  }
}
