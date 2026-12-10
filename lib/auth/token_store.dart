/// Keeps the tokens of the signed-in user. Subclass it to persist them; see
/// [read], [write] and [delete].
abstract class TokenStore {
  Token? _token;

  /// The id of the signed-in user, or null.
  String? get userId => _token?._userId;

  /// The current id token, or null.
  String? get idToken => _token?._idToken;

  /// The refresh token, or null.
  String? get refreshToken => _token?._refreshToken;

  /// When the id token expires, or null.
  DateTime? get expiry => _token?._expiry;

  /// Whether tokens are stored, which means a user is signed in.
  bool get hasToken => _token != null;

  /// Stores new tokens that expire in [expiresIn] seconds and persists them with [write].
  void setToken(
      String? userId, String idToken, String refreshToken, int expiresIn) {
    var expiry = DateTime.now().add(Duration(seconds: expiresIn));
    _token = Token(userId, idToken, refreshToken, expiry);
    write(_token);
  }

  /// Creates the store and restores the tokens with [read].
  TokenStore() {
    _token = read();
  }

  /// Force refresh - useful for testing
  void expireToken() {
    assert(_token != null);
    _token = Token(_token!._userId, _token!._idToken, _token!._refreshToken,
        DateTime.now());
    write(_token);
  }

  /// Removes the stored tokens and calls [delete].
  void clear() {
    _token = null;
    delete();
  }

  /// Restore the refresh token from storage, returns null if token isn't stored
  Token? read();

  /// Persist the refresh token
  void write(Token? token);

  /// Removes the persisted token.
  void delete();
}

/// Doesn't actually persist tokens. Useful for testing or in environments where
/// persistence isn't available but it's fine signing in for each session.
class VolatileStore extends TokenStore {
  @override
  Token? read() => null;

  @override
  void write(Token? token) {}

  @override
  void delete() {}
}

/// The tokens of a signed-in user, as handed to [TokenStore.write].
class Token {
  final String? _userId;
  final String _idToken;
  final String _refreshToken;
  final DateTime _expiry;

  /// Creates a token of the user with the given ids that expires at the given
  /// time.
  Token(this._userId, this._idToken, this._refreshToken, this._expiry);

  /// Creates a token from the map written by [toMap].
  Token.fromMap(Map<String, dynamic> map)
      : this(
          map['userId'],
          map['idToken'],
          map['refreshToken'],
          DateTime.parse(map['expiry']),
        );

  /// The token as a JSON-encodable map, convenient for persisting it.
  Map<String, dynamic> toMap() => {
        'userId': _userId,
        'idToken': _idToken,
        'refreshToken': _refreshToken,
        'expiry': _expiry.toIso8601String(),
      };
}
