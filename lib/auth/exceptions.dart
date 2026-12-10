import 'dart:convert';

/// Thrown when a Firebase Auth request fails or a refresh token is rejected.
///
/// [body] is the raw JSON response; [message] and [errorCode] are parsed from it.
class AuthException implements Exception {
  /// The raw JSON body of the failed response.
  final String body;

  /// The `error.message` of the response, for example `EMAIL_NOT_FOUND`.
  String get message => jsonDecode(body)['error']['message'];

  /// The first word of [message], which is the error code.
  String get errorCode => message.split(' ')[0];

  /// Creates an exception from the raw response [body].
  AuthException(this.body);

  @override
  String toString() => 'AuthException: $errorCode';
}

/// Thrown when an operation needs a signed-in user but nobody is signed in.
class SignedOutException implements Exception {
  @override
  String toString() =>
      'SignedOutException: Attempted to call a protected resource while signed out';
}
