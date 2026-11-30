import 'dart:async';

/// "The server rejected our token" (HTTP 401) as an event.
/// The HTTP layer reports it; AuthController reacts. This way dio doesn't
/// need to know about screens, and screens don't need to know about HTTP.
class SessionEvents {
  final _expired = StreamController<void>.broadcast();

  Stream<void> get expired => _expired.stream;

  void reportExpired() {
    if (!_expired.isClosed) _expired.add(null);
  }

  Future<void> close() => _expired.close();
}