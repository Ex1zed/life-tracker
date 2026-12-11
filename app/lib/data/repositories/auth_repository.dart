import 'package:dio/dio.dart';

import '../remote/token_storage.dart';

enum AuthError {
  invalidCode,
  invalidCredentials,
  usernameTaken,
  invalidForm,
  tooManyRequests,
  network,
  unknown,
}

/// Thrown by AuthRepository; the UI turns [error] into a message for the user.
class AuthException implements Exception {
  const AuthException(this.error);
  final AuthError error;

  @override
  String toString() => 'AuthException($error)';
}

/// Email sign-in against the backend and token storage.
class AuthRepository {
  AuthRepository(this._dio, this._tokens);

  final Dio _dio;
  final TokenStorage _tokens;

  Future<bool> isSignedIn() async => await _tokens.read() != null;

  /// Asks the server to send a 6-digit code to [email].
  Future<void> requestCode(String email) =>
      _guard(() => _dio.post('/auth/email/request', data: {'email': email}));

  /// Exchanges the code for an access token and stores it.
  Future<void> verifyCode(String email, String code) async {
    final response = await _guard(
      () => _dio.post<Map<String, dynamic>>(
        '/auth/email/verify',
        data: {'email': email, 'code': code},
      ),
    );
    await _tokens.write(response.data!['access_token'] as String);
  }

  Future<void> signInWithPassword(String username, String password) =>
      _passwordSession('login', {'username': username, 'password': password});

  Future<void> registerWithPassword(
    String username,
    String password,
    String email,
  ) => _passwordSession('register', {
    'username': username,
    'password': password,
    'email': email,
  });

  Future<void> _passwordSession(String action, Map<String, String> data) async {
    _requireSecureUrl();
    final response = await _guard(
      () =>
          _dio.post<Map<String, dynamic>>('/auth/password/$action', data: data),
    );
    final token = response.data?['access_token'];
    if (token is! String || token.isEmpty) {
      throw const AuthException(AuthError.unknown);
    }
    await _tokens.write(token);
  }

  void _requireSecureUrl() {
    final url = Uri.tryParse(_dio.options.baseUrl);
    const localHosts = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
    if (url == null ||
        (url.scheme != 'https' &&
            !(url.scheme == 'http' && localHosts.contains(url.host)))) {
      throw const AuthException(AuthError.network);
    }
  }

  Future<void> requestPasswordReset(String username) =>
      _accountAction('recovery/request', {'username': username});

  Future<void> resetPassword(String username, String code, String password) =>
      _accountAction('recovery/complete', {
        'username': username,
        'code': code,
        'password': password,
      });

  Future<void> requestEmailConfirmation() => _accountAction('email/request');

  Future<void> confirmEmail(String code) =>
      _accountAction('email/verify', {'code': code});

  Future<void> _accountAction(
    String action, [
    Map<String, String>? data,
  ]) async {
    _requireSecureUrl();
    await _guard(() => _dio.post('/auth/password/$action', data: data));
  }

  /// The signed-in user from GET /me. A record: two named values,
  /// no separate class needed for something this small.
  Future<({String id, String? email})> fetchMe() async {
    final response = await _guard(() => _dio.get<Map<String, dynamic>>('/me'));
    final data = response.data!;
    return (id: data['id'] as String, email: data['email'] as String?);
  }

  /// Email of the signed-in user (for the settings screen).
  Future<String?> fetchMyEmail() async => (await fetchMe()).email;

  Future<void> signOut() => _tokens.delete();

  /// Converts Dio errors into AuthException, so the UI doesn't know about HTTP.
  Future<T> _guard<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 400) throw const AuthException(AuthError.invalidCode);
      if (status == 401) {
        throw const AuthException(AuthError.invalidCredentials);
      }
      if (status == 409) throw const AuthException(AuthError.usernameTaken);
      if (status == 422) throw const AuthException(AuthError.invalidForm);
      if (status == 429) throw const AuthException(AuthError.tooManyRequests);
      if (e.response == null) throw const AuthException(AuthError.network);
      throw const AuthException(AuthError.unknown);
    }
  }
}
