import 'package:grpc/grpc.dart';

/// Authenticates requests with Google Application Default Credentials, or with
/// the emulator's `owner` token when [useEmulator] is set.
class ApplicationDefaultAuthenticator {
  /// Creates an authenticator.
  ApplicationDefaultAuthenticator({required this.useEmulator});

  /// Whether requests go to the emulator.
  final bool useEmulator;

  late final Future<HttpBasedAuthenticator> _delegate =
      applicationDefaultCredentialsAuthenticator([
    'https://www.googleapis.com/auth/datastore',
  ]);

  /// Adds the credentials to [metadata].
  Future<void> authenticate(Map<String, String> metadata, String uri) async {
    if (useEmulator) {
      metadata['authorization'] = 'Bearer owner';

      return;
    }
    return (await _delegate).authenticate(metadata, uri);
  }
}
