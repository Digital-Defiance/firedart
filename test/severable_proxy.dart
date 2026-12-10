import 'dart:io';

/// A TCP proxy whose connections can be cut to simulate network failures.
class SeverableProxy {
  final ServerSocket _server;
  final String _targetHost;
  final int _targetPort;
  final _sockets = <Socket>{};

  SeverableProxy._(this._server, this._targetHost, this._targetPort) {
    _server.listen(_forward);
  }

  /// Forwards to [host]:[port]. Pass [listenPort] to reuse an earlier port.
  static Future<SeverableProxy> start(
    String host,
    int port, {
    int listenPort = 0,
  }) async => SeverableProxy._(
    await ServerSocket.bind('127.0.0.1', listenPort),
    host,
    port,
  );

  int get port => _server.port;

  int get openConnections => _sockets.length;

  Future<void> _forward(Socket client) async {
    final upstream = await Socket.connect(_targetHost, _targetPort);
    _sockets
      ..add(client)
      ..add(upstream);
    void drop() {
      client.destroy();
      upstream.destroy();
      _sockets
        ..remove(client)
        ..remove(upstream);
    }

    client.listen(upstream.add, onDone: drop, onError: (_) => drop());
    upstream.listen(client.add, onDone: drop, onError: (_) => drop());
  }

  void severConnections() {
    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
    _sockets.clear();
  }

  Future<void> close() async {
    severConnections();
    await _server.close();
  }
}
