import 'package:firedart/auth/firebase_auth.dart';
import 'package:firedart/emulator.dart';
import 'package:firedart/firestore/application_default_authenticator.dart';
import 'package:firedart/firestore/token_authenticator.dart';

import 'firestore_gateway.dart';
import 'models.dart';

export 'package:firedart/emulator.dart';

/// A Firestore database accessed over gRPC.
///
/// Call [Firestore.initialize] once and use [Firestore.instance], or create
/// separate instances with the constructor (for example one per database).
/// [Firestore.initialize] authenticates requests with the signed-in
/// [FirebaseAuth] user if [FirebaseAuth] was initialized first, otherwise they
/// are sent without credentials.
class Firestore {
  /* Singleton interface */
  static Firestore? _instance;

  /// Initializes the singleton [Firestore] instance.
  ///
  /// [databaseId] selects a named database of the project and defaults to
  /// `(default)`. The database must already exist (create it in the Firebase
  /// console or with `gcloud firestore databases create`). The instance, and
  /// all references, queries, streams, batches and transactions created from
  /// it, use that database only. To use several databases, create one
  /// [Firestore] instance for each.
  static Firestore initialize(
    String projectId, {
    bool useApplicationDefaultAuth = false,
    String? databaseId,
    Emulator? emulator,
  }) {
    if (initialized) {
      throw Exception('Firestore instance was already initialized');
    }
    final RequestAuthenticator? authenticator;
    if (useApplicationDefaultAuth) {
      authenticator =
          ApplicationDefaultAuthenticator(
            useEmulator: emulator != null,
          ).authenticate;
    } else {
      FirebaseAuth? auth;
      try {
        auth = FirebaseAuth.instance;
      } catch (e) {
        // FirebaseAuth isn't initialized
      }

      authenticator = TokenAuthenticator.from(auth)?.authenticate;
    }
    _instance = Firestore(
      projectId,
      databaseId: databaseId,
      authenticator: authenticator,
      emulator: emulator,
    );
    return _instance!;
  }

  /// Whether [initialize] has been called.
  static bool get initialized => _instance != null;

  /// The singleton created by [initialize]. Throws an [Exception] if
  /// [initialize] has not been called.
  static Firestore get instance {
    if (!initialized) {
      throw Exception(
        "Firestore hasn't been initialized. Please call Firestore.initialize() before using it.",
      );
    }
    return _instance!;
  }

  /* Instance interface */
  final FirestoreGateway _gateway;

  /// Creates a [Firestore] instance for [projectId].
  ///
  /// Most apps should call [Firestore.initialize] once and use
  /// [Firestore.instance]. This constructor is public for the cases the
  /// singleton cannot cover: several databases (one instance per
  /// [databaseId]), custom [authenticator]s, and tests or emulators with
  /// their own settings.
  ///
  /// [databaseId] selects a named database of the project and defaults to
  /// `(default)`. The database must already exist (create it in the Firebase
  /// console or with `gcloud firestore databases create`). Everything created
  /// from this instance uses that database only; create one instance for each
  /// database you need.
  Firestore(
    String projectId, {
    String? databaseId,
    RequestAuthenticator? authenticator,
    Emulator? emulator,
  }) : _gateway = FirestoreGateway(
         projectId,
         databaseId: databaseId,
         authenticator: authenticator,
         emulator: emulator,
       ),
       assert(projectId.isNotEmpty);

  /// Returns a [DocumentReference] or a [CollectionReference] for [path],
  /// depending on whether it has an even or odd number of segments.
  Reference reference(String path) => Reference.create(_gateway, path);

  /// Returns a reference to the collection at [path].
  ///
  /// Throws an [Exception] if [path] does not point to a collection.
  CollectionReference collection(String path) =>
      CollectionReference(_gateway, path);

  /// Returns a reference to the document at [path]. This does not read
  /// anything.
  ///
  /// Throws an [Exception] if [path] does not point to a document.
  DocumentReference document(String path) => DocumentReference(_gateway, path);

  /// Returns a query over all collections with the id [collectionId], at any
  /// depth of the database, like `collectionGroup` in the official SDKs.
  ///
  /// The query supports `where`, `orderBy`, `limit`, `get()` and `stream` like
  /// any other [QueryReference]. The returned [Document]s have their full
  /// `path` (e.g. `/users/u1/posts/p1/items/c`), while `id` is only the last
  /// segment. A plain `collection(id)` only returns the documents of the
  /// collection at that exact path.
  ///
  /// Throws an [ArgumentError] if [collectionId] is empty or contains a `/`.
  ///
  /// Production Firestore needs a collection group index (with query scope
  /// "Collection group") for queries that filter or order; the emulator does
  /// not enforce indexes.
  QueryReference collectionGroup(String collectionId) {
    if (collectionId.isEmpty || collectionId.contains('/')) {
      throw ArgumentError.value(
        collectionId,
        'collectionId',
        'must be a non-empty collection id without "/"',
      );
    }
    return QueryReference.collectionGroup(_gateway, collectionId);
  }

  /// Creates a [WriteBatch] that applies several writes atomically.
  WriteBatch batch() => WriteBatch(_gateway);

  /// Runs [handler] in a transaction and returns its result.
  ///
  /// Read documents with [Transaction.get] first, then buffer writes on the
  /// [Transaction]; they are committed atomically when [handler] returns. If
  /// the server aborts the transaction (for example because another client
  /// changed a document that was read), [handler] runs again in a new
  /// transaction, so it must not have side effects other than through the
  /// [Transaction]. After [maxAttempts] runs the last [GrpcError] is thrown.
  ///
  /// If [handler] throws, the transaction is rolled back and the exception is
  /// rethrown without a retry. Other commit errors are rethrown as well.
  /// Throws [ArgumentError] if [maxAttempts] is less than 1.
  Future<T> runTransaction<T>(
    Future<T> Function(Transaction transaction) handler, {
    int maxAttempts = 5,
  }) {
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'must be >= 1');
    }
    return _gateway.runTransaction(handler, maxAttempts);
  }

  /// Closes the connection and all running streams.
  void close() {
    _gateway.close();
  }
}
