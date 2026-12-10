import 'dart:convert';

import 'package:firedart/auth/token_provider.dart';
import 'package:http/http.dart' as http;

/// An HTTP client that prints every request and response, for debugging.
class VerboseClient extends http.BaseClient {
  final http.Client _client;

  /// Creates a client that logs the traffic of a default [http.Client].
  VerboseClient() : _client = http.Client();

  /// Sends [request] and prints it and its response.
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    print('--> ${request.method} ${request.url}');
    print(request.headers);
    print((request as http.Request).body);

    var response = await _client.send(request);
    print(
      '<-- ${response.statusCode} ${response.reasonPhrase} ${response.request?.url}',
    );
    var loggedStream = response.stream.map((event) {
      print(utf8.decode(event));
      return event;
    });

    return http.StreamedResponse(
      loggedStream,
      response.statusCode,
      headers: response.headers,
      contentLength: response.contentLength,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
      request: response.request,
    );
  }
}

/// An HTTP client that adds the project's API key to each request.
class KeyClient extends http.BaseClient {
  /// The client that sends the requests.
  final http.Client client;
  /// The API key added as the `key` query parameter.
  final String apiKey;

  /// Creates a client that sends requests with [client] and adds [apiKey].
  KeyClient(this.client, this.apiKey);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!request.url.queryParameters.containsKey('key')) {
      var query = Map<String, String>.from(request.url.queryParameters)
        ..['key'] = apiKey;
      var url = request.url.replace(queryParameters: query);
      request =
          http.Request(request.method, url)
            ..headers.addAll(request.headers)
            ..bodyBytes = (request as http.Request).bodyBytes;
    }
    return client.send(request);
  }
}

/// An HTTP client that adds the id token of the signed-in user to each JSON
/// request body.
class UserClient extends http.BaseClient {
  /// The client that adds the API key.
  final KeyClient client;
  /// The source of the id token.
  final TokenProvider tokenProvider;

  /// Creates a client that signs requests with the token of [tokenProvider].
  UserClient(this.client, this.tokenProvider);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var body = json.decode((request as http.Request).body);
    request =
        http.Request(request.method, request.url)
          ..headers.addAll({
            ...request.headers,
            'content-type': 'application/json',
          })
          ..body = json.encode({
            ...body,
            'idToken': await tokenProvider.idToken,
          });
    return client.send(request);
  }
}
