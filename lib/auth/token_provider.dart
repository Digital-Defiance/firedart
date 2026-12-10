import 'dart:async';
import 'dart:convert';

import 'package:firedart/auth/client.dart';
import 'package:firedart/auth/token_store.dart';
import 'package:firedart/emulator.dart';

import 'exceptions.dart';

const _tokenExpirationThreshold = Duration(seconds: 30);

/// Internal: keeps the tokens of the signed-in user in a [TokenStore], refreshes
/// the id token and reports the sign-in state.
class TokenProvider {
  /// The client used to refresh the id token.
  final KeyClient client;
  final TokenStore _tokenStore;

  final StreamController<bool> _signInStateStreamController;
  final StreamController<bool> _authStateController =
      StreamController<bool>.broadcast();

  final String _refreshUrl;

  /// Creates a provider that stores tokens in the given [TokenStore].
  TokenProvider(this.client, this._tokenStore, {Emulator? emulator})
    : _signInStateStreamController = StreamController<bool>(),
      _refreshUrl =
          emulator == null
              ? 'https://securetoken.googleapis.com/v1/token'
              : 'http://${emulator.host}:${emulator.port}/securetoken.googleapis.com/v1/token';

  /// The id of the signed-in user, or null.
  String? get userId => _tokenStore.userId;

  /// The refresh token, or null.
  String? get refreshToken => _tokenStore.refreshToken;

  /// Whether a user is signed in.
  bool get isSignedIn => _tokenStore.hasToken;

  /// Emits every sign-in state change. Single-subscription.
  Stream<bool> get signInState => _signInStateStreamController.stream;

  /// Emits the current sign-in state to each new listener, then every change.
  Stream<bool> get authStateChanges => Stream<bool>.multi((listener) {
    // Both steps run synchronously, so no change can fall between them.
    listener.add(isSignedIn);
    final subscription = _authStateController.stream.listen(listener.addSync);
    listener.onCancel = subscription.cancel;
  }, isBroadcast: true);

  /// The id token, refreshed first if it expires within 30 seconds. Throws a
  /// [SignedOutException] if signed out.
  Future<String> get idToken async {
    if (!isSignedIn) throw SignedOutException();

    if (_tokenStore.expiry!
        .subtract(_tokenExpirationThreshold)
        .isBefore(DateTime.now().toUtc())) {
      await _refresh();
    }
    return _tokenStore.idToken!;
  }

  /// Stores the tokens of a sign-in response and reports the new state.
  void setToken(Map<String, dynamic> map) {
    _tokenStore.setToken(
      map['localId'] ?? _userIdFromIdToken(map['idToken']),
      map['idToken'],
      map['refreshToken'],
      int.parse(map['expiresIn']),
    );
    _notifyState();
  }

  /// Clears the tokens and reports the new state.
  void signOut() {
    _tokenStore.clear();
    _notifyState();
  }

  Future _refresh() async {
    var response = await client.post(
      Uri.parse(_refreshUrl),
      body: {
        'grant_type': 'refresh_token',
        'refresh_token': _tokenStore.refreshToken,
      },
    );

    switch (response.statusCode) {
      case 200:
        var map = json.decode(response.body);
        _tokenStore.setToken(
          map['localId'] ?? _tokenStore.userId,
          map['id_token'],
          map['refresh_token'],
          int.parse(map['expires_in']),
        );
        break;
      case 400:
        signOut();
        throw AuthException(response.body);
    }
  }

  /// The signInWithCustomToken response has no `localId`; the user id is a
  /// claim of the id token instead.
  static String? _userIdFromIdToken(String? idToken) {
    try {
      final payload = idToken!.split('.')[1];
      final claims = json.decode(
        utf8.decode(base64Url.decode(base64Url.normalize(payload))),
      );
      return claims['user_id'] ?? claims['sub'];
    } catch (_) {
      return null;
    }
  }

  void _notifyState() {
    _signInStateStreamController.add(isSignedIn);
    _authStateController.add(isSignedIn);
  }
}
