/// Host and port of a Firebase emulator (Firestore or Auth).
class Emulator {
  /// Creates an [Emulator] at [host] and [port].
  Emulator(this.host, this.port);
  /// The host name or address the emulator listens on.
  final String host;
  /// The port the emulator listens on.
  final int port;
}
