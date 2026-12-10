import 'dart:convert';

import 'package:firedart/auth/client.dart';
import 'package:firedart/auth/token_provider.dart';
import 'package:firedart/emulator.dart';

import 'exceptions.dart';
import 'user_gateway.dart';

/// Internal: the Identity Toolkit requests behind [FirebaseAuth].
class AuthGateway {
  /// The client that adds the API key.
  final KeyClient client;
  /// Receives the tokens of each successful sign-in.
  final TokenProvider tokenProvider;

  final String _baseUrl;

  /// Creates a gateway; [emulator] redirects the requests to the Auth emulator.
  AuthGateway(this.client, this.tokenProvider, {Emulator? emulator})
    : _baseUrl =
          emulator == null
              ? 'https://identitytoolkit.googleapis.com'
              : 'http://${emulator.host}:${emulator.port}/identitytoolkit.googleapis.com';

  /// Creates an account and signs in.
  Future<User> signUp(String email, String password) => _auth('signUp', {
    'email': email,
    'password': password,
  }).then(User.fromMap);

  /// Signs in with email and password.
  Future<User> signIn(String email, String password) => _auth(
    'signInWithPassword',
    {'email': email, 'password': password},
  ).then(User.fromMap);

  /// Signs in with a custom token.
  Future<void> signInWithCustomToken(String token) => _auth(
    'signInWithCustomToken',
    {'token': token, 'returnSecureToken': true},
  );

  /// Creates an anonymous account and signs in.
  Future<User> signInAnonymously() => _auth('signUp', {}).then(User.fromMap);

  /// Sends a password reset email.
  Future<void> resetPassword(String email) =>
      _post('sendOobCode', {'requestType': 'PASSWORD_RESET', 'email': email});

  Future<Map<String, dynamic>> _auth(
    String method,
    Map<String, dynamic> payload,
  ) async {
    final body = {...payload, 'returnSecureToken': true};

    final map = await _post(method, body);

    tokenProvider.setToken(map);
    return map;
  }

  Future<Map<String, dynamic>> _post(
    String method,
    Map<String, dynamic> body,
  ) async {
    final requestUrl = '$_baseUrl/v1/accounts:$method';

    final response = await client.post(
      Uri.parse(requestUrl),
      headers: {'content-type': 'application/json'},
      body: json.encode(body),
    );

    if (response.statusCode != 200) {
      throw AuthException(response.body);
    }

    return json.decode(response.body);
  }
}
