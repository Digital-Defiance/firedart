import 'dart:convert';

import 'package:firedart/auth/client.dart';
import 'package:firedart/auth/token_provider.dart';
import 'package:firedart/emulator.dart';

/// Internal: the account requests behind [FirebaseAuth] that need a signed-in
/// user.
class UserGateway {
  final UserClient _client;

  final String _baseUrl;

  /// Creates a gateway that signs requests with tokens from [tokenProvider].
  UserGateway(
    KeyClient client,
    TokenProvider tokenProvider, {
    Emulator? emulator,
  }) : _client = UserClient(client, tokenProvider),
       _baseUrl =
           emulator == null
               ? 'https://identitytoolkit.googleapis.com'
               : 'http://${emulator.host}:${emulator.port}/identitytoolkit.googleapis.com';

  /// Sends a verification email to the signed-in user.
  Future<void> requestEmailVerification({String? langCode}) => _post(
    'sendOobCode',
    {'requestType': 'VERIFY_EMAIL'},
    headers: {if (langCode != null) 'X-Firebase-Locale': langCode},
  );

  /// Reads the profile of the signed-in user.
  Future<User> getUser() async {
    var map = await _post('lookup', {});
    return User.fromMap(map['users'][0]);
  }

  /// Changes the password of the signed-in user.
  Future<void> changePassword(String password) async {
    await _post('update', {'password': password});
  }

  /// Updates the display name and/or photo URL.
  Future<void> updateProfile(String? displayName, String? photoUrl) async {
    assert(displayName != null || photoUrl != null);
    await _post('update', {
      if (displayName != null) 'displayName': displayName,
      if (photoUrl != null) 'photoUrl': photoUrl,
    });
  }

  /// Deletes the account of the signed-in user.
  Future<void> deleteAccount() async {
    await _post('delete', {});
  }

  Future<Map<String, dynamic>> _post<T>(
    String method,
    Map<String, String> body, {
    Map<String, String>? headers,
  }) async {
    var requestUrl = '$_baseUrl/v1/accounts:$method';

    var response = await _client.post(
      Uri.parse(requestUrl),
      body: json.encode(body),
      headers: headers,
    );

    return json.decode(response.body);
  }
}

/// A Firebase Auth user account.
class User {
  /// The user id (`localId`).
  final String id;
  /// The display name, or null if not set.
  final String? displayName;
  /// The URL of the profile photo, or null if not set.
  final String? photoUrl;
  /// The email address, or null for accounts without one (for example anonymous).
  final String? email;
  /// Whether the email address is verified; null if the server did not say.
  final bool? emailVerified;

  /// Creates a [User] from a JSON [map] of the Identity Toolkit API.
  User.fromMap(Map<String, dynamic> map)
    : id = map['localId'],
      displayName = map['displayName'],
      photoUrl = map['photoUrl'],
      email = map['email'],
      emailVerified =
          map['emailVerified'] ?? _emailVerifiedClaim(map['idToken']);

  /// The sign-in and sign-up responses carry no `emailVerified` field, but the
  /// id token has an `email_verified` claim.
  static bool? _emailVerifiedClaim(String? idToken) {
    try {
      final payload = idToken!.split('.')[1];
      final claims = json.decode(
        utf8.decode(base64Url.decode(base64Url.normalize(payload))),
      );
      return claims['email_verified'];
    } catch (_) {
      return null;
    }
  }

  /// The user as a JSON map, the inverse of [User.fromMap].
  Map<String, dynamic> toMap() => {
    'localId': id,
    'displayName': displayName,
    'photoUrl': photoUrl,
    'email': email,
    'emailVerified': emailVerified,
  };

  @override
  String toString() => toMap().toString();
}
