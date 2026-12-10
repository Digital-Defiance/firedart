## 1.0.0
- This is the Digital-Defiance fork of cachapa/firedart. It is used as a git dependency and is not published to pub.dev. Changes since upstream 0.9.8 follow.
- Add dartdoc comments to the public API (#120)
- **Breaking:** the generated Firestore types and the internal `FirestoreGateway` no longer appear in the public API of `Document`, `Reference`, `CollectionReference`, `DocumentReference`, `QueryReference`, `WriteBatch` and `Transaction`. Their constructors (which took a `FirestoreGateway` or a generated `Document`) are annotated `@internal`; use `Firestore.document`, `collection`, `collectionGroup`, `batch` and `runTransaction` instead. The `CollectionReference.gateway` field is removed. `RequestAuthenticator` is exported from `package:firedart/firedart.dart` (#141)
- Add `FirebaseAuth.authStateChanges`, a broadcast stream that emits the current sign-in state to each new listener before reporting changes, like the official SDKs' auth state listenables. `signInState` is unchanged (#132)
- Fix `User.emailVerified` being null on the `User` returned by `signUp` and `signIn`; it is now read from the id token (#75)
- Add `Firestore.collectionGroup` to query all collections with a given id, with `where`, `orderBy`, `limit`, `get` and `stream` (#92, #48)
- Fix the local order of query stream results with equal sort values across different parents: ties are now broken by document path segment by segment, like Firestore
- Fix `Document.path`, `id` and `reference` for databases whose id contains `documents`
- Send the `google-cloud-resource-prefix` header with every Firestore request, as the official SDKs do, so named databases (`databaseId`) can be used (#147). Documented `databaseId` on `Firestore.initialize` and `Firestore`
- Fix `update` and queries failing with `Invalid property path` for field names with a leading digit, hyphens, spaces, dots or other special characters (#70). Write map keys are literal field names; in `where` and `orderBy` dots separate nested fields and backticks quote a name containing a dot
- Add `isNotEqualTo` and `notIn` to `where` (#49)
- Add `SetOptions(merge: true)` to `set` on documents, `WriteBatch` and `Transaction` (#71)
- Add `FieldValue.increment` for `set`/`update`, `WriteBatch` and `Transaction` (#63)
- Add `FieldValue.serverTimestamp` (not requested upstream; it uses the same field-transform mechanism)
- Add `FieldValue.arrayUnion` and `FieldValue.arrayRemove` for `set`/`update`, `WriteBatch` and `Transaction` (#85, #29)
- Add `Firestore.runTransaction` with automatic retry on abort (#146)
- Add `WriteBatch` via `Firestore.batch()` for atomic batched writes (#90, #126)
- Fix `userId` being null after `signInWithCustomToken`
- Add `QueryReference.stream` to listen to queries (#122, #88, #69)
- Update to grpc 5 and protobuf 6 (requires Dart SDK 3.7+)
- Regenerate Firestore RPC stubs from current googleapis protos using protoc_plugin 25.1.0
- Use well-known types from package:protobuf instead of bundled copies
- Add Firebase Auth emulator support via `emulator:` on `FirebaseAuth` (#123); auth requests are now sent as JSON
- Fix Firestore Listen requests failing with `Database name ... has extra characters` (#121)
- Tests run against the Firebase emulators (`tool/test.sh`); drop dev dependency firebase_admin
- Fix collection streams keeping deleted documents (#118)
- Fix collection streams opened while another stream on the same collection is active never emitting the current documents, including documents deleted before (#86)
- Fix Firestore requests failing with `SignedOutException` when no user is signed in; they are now sent without credentials (#113)
- Fix the Firestore client switching from the emulator to production after a failed call (#102)
## 0.9.8
- Add retry functionality to Firestore streams (fum36205)
- Regenerate RPC stubs (fum36205)

## 0.9.7

- Add ability to check if Firestore or FirebaseAuth are already initialized (eximius313)

## 0.9.6

- Make the GrpcError class visible to clients

## 0.9.5

- Fix closing connections properly (@nullbtb)
- Add optional HTTP client to FirebaseAuth (@nullbtb)
- Add example using Application Default Credentials (@nullbtb)

## 0.9.4

- Remove superfluous error log (@simonbengtsson)
- Update http dependency

## 0.9.3

- Add support for signInWithCustomToken authentication (@eximius313)

## 0.9.2+1

- Update documentation

## 0.9.2

- Add option to use application default auth (@Kirpal)

## 0.9.1+1

- Update license

## 0.9.1

- Add support for Firebase emulator (@willhlas)
- Add confirmation email locale parameter (@dev-tryit)
- Update dependencies

## 0.9.0+1

- Migrate code to NNBD
- Update dependencies and regenerate RPC stubs

## 0.8.3

- Update dependencies and regenerate RPC stubs

## 0.8.2

- Add anonymous sign-in (thanks @bierbaumtim)

## 0.8.1

- Add SignedOutException when calling protected methods while signed out
- Add AuthException with error details to all Auth calls

## 0.8.0+1

- Update documentation

## 0.8.0

- Implement collection queries (thanks @SwissCheese)
- Improve translation between Dart and Firebase data types

## 0.7.2

- Logout user on account deletion

## 0.7.1

- Fix requesting email confirmation
- Add User.toMap() method

## 0.7.0

- Implement paging
- Expose document creation and update times
- Fix collections only returning up to 20 documents

## 0.6.5

- Return user on signup and signin
- Expose Firebase user id
- Fix code warnings

## 0.6.4

- Update to latest Firebase auth endpoints
- Remove dart:io dependency
- Throw exception on auth errors

## 0.6.3

- Fix linter warnings

## 0.6.2

- Update Protobug and GRPC dependencies to latest versions

## 0.6.1

- Add generic Reference factory

## 0.6.0

- Implement collection streaming
- Deprecate some getter methods in favour of dart's getter syntax

## 0.5.1

- Improve token storage

## 0.5.0+1

- Cleanup to satisfy dart pub analysis

## 0.5.0

- Refactor the code to use RPC instead of REST for Firestore.
- Implement listening to document real-time updates.

## 0.1.0

- Fix issues identified in the dart pub analysis.

## 0.0.1

- Initial release.
