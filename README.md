# Firedart 🔥🎯


A dart-native implementation of the Firebase Auth and Firestore SDKs.

> **This is a maintained fork of [cachapa/firedart](https://github.com/cachapa/firedart)**, all credit for the original library goes to its author and contributors. It is licensed under the same Apache 2.0 license. The fork updates the library to grpc 5 and protobuf 6 with regenerated Firestore stubs, runs its tests against the Firebase emulators, and adds query streams, transactions, batched writes, `FieldValue`, set with merge, `!=` queries, collection groups, named databases and several stream and auth fixes (see the [changelog](CHANGELOG.md)). Some of these changes are also proposed upstream.

This library attempts to minimize dependencies with the intention of making it able to run in any environment capable of executing dart code. Currently it has been successfully tested using the dart runtime (`x86-64` and `arm32`) as well as on Flutter Android, iOS and Desktop.

Firedart currently implements a subset of `Firebase Auth` and `Firestore`.

## Dependencies

This fork is not published to pub.dev. Add it to your `pubspec.yaml` as a git dependency, pinned to a release tag:

``` yaml
dependencies:
  firedart:
    git:
      url: https://github.com/Digital-Defiance/firedart.git
      ref: v1.0.0
```

If another package in your dependency tree depends on the pub.dev `firedart`, add a `dependency_overrides` entry with the same git block.

## Firebase Auth

The `FirebaseAuth` class implements the necessary functionality for managing accounts. It currently only supports `Email/Password` sign-in and `anonymous` sign-in, so make sure these are enabled under `Authentication` -> `Sign-in Method`.

You'll also need to go to your `Firebase Console`, open `Project Settings` and under the `General` tab copy the `Web API Key`.

> **Note: in order to reduce external dependencies this library doesn't include a mechanism for persisting tokens. Please look at the following examples based on [SharedPreferences](https://gist.github.com/cachapa/539dd1007fcf097179040f4056cdd4c7) and [Hive](https://gist.github.com/cachapa/33944987bd8fe6c6ba84021cecef8fb7).**

### Usage

``` dart
import 'package:firedart/firedart.dart';
```

`FirebaseAuth` has a singleton version which should be enough for most use cases. You'll need to initialise it with your API key and a token store (see note above):

``` dart
FirebaseAuth.initialize(apiKey, await HiveStore.create());
await FirebaseAuth.instance.signIn(email, password);
var user = await FirebaseAuth.instance.getUser();
```

Alternatively you can instantiate your own `FirebaseAuth` object:

``` dart
var firebaseAuth = FirebaseAuth.(apiKey, await PreferencesStore());
await firebaseAuth.signIn(email, password);
var user = await firebaseAuth.getUser();
```

Several writes can be applied atomically with a `WriteBatch`; either all of them succeed or none does:
``` dart
var batch = firestore.batch();
batch.set(firestore.document("users/alice"), {"name": "Alice"});
batch.update(firestore.document("users/bob"), {"score": 10});
batch.delete(firestore.document("users/carol"));
await batch.commit();
```

`set` replaces the whole document. Pass `SetOptions(merge: true)` to merge the data into the existing document instead (other fields are kept, nested maps are merged field by field, and the document is created if it is missing). This also works in batches and transactions:
```dart
await firestore.document("users/alice").set({"score": 10}, SetOptions(merge: true));
batch.set(firestore.document("users/bob"), {"score": 5}, SetOptions(merge: true));
```
Field names can contain any characters, such as `user-id`, `my field` or `1st`. Keys of the maps you write (`set`, `update`, `create`, batches and transactions) are always literal field names, so a key with a dot like `"a.b"` is one field, not a nested path. In `where` and `orderBy` a dot separates nested fields (`"address.city"`); wrap a name that contains a dot in backticks to address it as one field:
```dart
await doc.update({"user-id": 1, "1st": true, "a.b": 2});
await users.where("address.city", isEqualTo: "Oslo").get(); // nested field city in map address
await users.where("`a.b`", isEqualTo: 2).get(); // the field named a.b
```
Reads and writes that depend on each other can run in a transaction. The handler may run more than once if the server aborts the transaction, so do all reads with `txn.get` first and keep side effects inside the transaction:
```dart
await firestore.runTransaction((txn) async {
  var counter = firestore.document("stats/counter");
  var n = (await txn.get(counter))["n"];
  txn.update(counter, {"n": n + 1});
});
```
Array fields can be changed on the server with `FieldValue.arrayUnion` and `FieldValue.arrayRemove`, in `set`, `update`, batches and transactions. Concurrent writers do not overwrite each other:
```dart
var post = firestore.document("posts/1");
await post.update({"tags": FieldValue.arrayUnion(["dart", "firestore"])});
await post.update({"tags": FieldValue.arrayRemove(["firestore"])});

var batch = firestore.batch();
batch.update(post, {"stats": {"labels": FieldValue.arrayUnion(["new"])}});
await batch.commit();
```
`FieldValue.increment` changes a number on the server, so concurrent counters do not lose updates, and `FieldValue.serverTimestamp` stores the server time:
```dart
await firestore.document("stats/counter").update({
  "n": FieldValue.increment(1),
  "updatedAt": FieldValue.serverTimestamp(),
});
```
To use a named database instead of `(default)`, pass its id. An instance talks to one database; create one `Firestore` per database. The database must already exist (Firebase console or `gcloud firestore databases create`).
``` dart
Firestore.initialize(projectId, databaseId: "my-db");
var other = Firestore(projectId, databaseId: "other-db");
```
To query every collection with a given id, whatever its parent (like `collectionGroup` in the official SDKs), use `collectionGroup`. It returns a query, so `where`, `orderBy`, `limit`, `get()` and `stream` work as usual. `Document.path` is the full path (e.g. `/posts/p1/comments/c1`) and `Document.id` its last segment.
``` dart
var comments = await firestore
    .collectionGroup("comments")
    .where("author", isEqualTo: "me")
    .orderBy("createdAt")
    .limit(10)
    .get();
firestore.collectionGroup("comments").orderBy("createdAt").stream.listen((comments) {
  // All comments of all posts
});
```
Production Firestore needs a collection group index for such queries when they filter or order (the emulator does not enforce indexes).

Further usage examples can be found in the [integration tests](test/firebase_auth_test.dart).

### Auth emulator
Pass an `Emulator` to talk to the [Firebase Auth emulator](https://firebase.google.com/docs/emulator-suite) instead of Google's servers:
``` dart
FirebaseAuth.initialize(apiKey, VolatileStore(), emulator: Emulator('127.0.0.1', 9099));
```
### Authentication providers

* Anonymous
* Email/Password
* Custom tokens
* Google app credentials (i.e. service-account.json)

## Firestore

The `Firestore` class is a basic implementation of the service's RPC interface. The API is similar (but not identical) to that of the official SDK.

### Usage

``` dart
import 'package:firedart/firedart.dart';
```

As with `FirebaseAuth`, `Firestore` offers a singleton version that needs to be initialised with your `Project ID`, which you can find under `Project Settings` -> `General`:

``` dart
Firestore.initialize(projectId);
var map = await Firestore.instance.collection("users").get();
var users = UserCollection.fromMap(map);
```

You can also instantiate your own `Firestore` object. Please note that if your database requires authenticated access, you'll need to pass along an instance of `FirebaseAuth`.

``` dart
var firebaseAuth = FirebaseAuth.(apiKey, await HiveStore());
var auth = TokenAuthenticator.from(auth)?.authenticate;
var firestore = Firestore(projectId, authenticator: firebaseAuth);

await firebaseAuth.signIn(email, password);
var map = await firestore.collection("users").get();
var users = UserCollection.fromMap(map);
```

Further usage examples can be found in the [integration tests](test/firestore_test.dart).

### Limitations

* The data is not cached locally.
* Failed writes (e.g. due to network errors) are not retried.

### Regenerating the RPC stubs

The Firestore RPC stubs are based on Google's official protobuf definition files from [googleapis](https://github.com/googleapis/googleapis).

To regenerate them, you will need to check out both [googleapis](https://github.com/googleapis/googleapis) and [protobuf](https://github.com/google/protobuf).

Set the `PROTOBUF` and `GOOGLEAPIS` environment variables to point to your clones of the above repositories respectively, and then run:

```sh
$ tool/regenerate.sh
```

## Debugging

For debugging `Firebase Auth` you can use `VerboseClient`, an HTTP client that logs all communication to the console. The logs can expose sensitive data including passwords and keys, so it's recommended to only enable it for development builds. In Flutter this can be achieved using the `kReleaseMode` constant from the `foundation` package:

``` dart
var client = !kReleaseMode ? VerboseClient() : http.Client();
var firebaseAuth = FirebaseAuth(apiKey, await PreferencesStore(), httpClient: client);
```

## Securing Tokens

If you're running your code in an environment that requires securing access tokens, you can extend `TokenStore` to persist data in a secure maner, e.g. by encrypting the data or storing it in an external vault. Example implementations can be found in [token_store.dart](https://github.com/cachapa/firedart/blob/master/lib/auth/token_store.dart).

## Testing
The tests run against the Firebase Emulator Suite (Auth and Firestore), so no Firebase project, API key or credentials are needed. They use the `demo-firedart` project id, which the emulators never forward to a real project.

Requirements: Java 11+ and Node.js. [firebase-tools](https://firebase.google.com/docs/cli) is used through `npx` if it isn't installed.
``` sh
tool/test.sh                              # whole suite
tool/test.sh test/firestore_stream_test.dart   # one file
```
This wraps `firebase emulators:exec --only auth,firestore --project demo-firedart "dart test"`; the ports default to Auth 9099 and Firestore 8080 (as in `firebase.json`). If a port is already in use, override it, e.g. `FIRESTORE_PORT=8085 tool/test.sh` or `AUTH_PORT=9100 tool/test.sh`. Test files share one emulator instance and run one at a time (`dart_test.yaml`).

`test/live/` holds tests that need a real Firebase project. They are skipped unless `GOOGLE_APPLICATION_CREDENTIALS` and `FIREBASE_PROJECT_ID` are set.
