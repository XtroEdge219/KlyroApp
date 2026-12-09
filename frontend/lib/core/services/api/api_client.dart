import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'error_copy.dart';

/// A failed API call, with a message that is safe to show the user.
class ApiException implements Exception {
  final int? status;
  final String message;

  /// Machine-readable reason from the server, e.g. `email_taken`.
  final String? code;

  /// True when the server could not be reached at all.
  final bool network;

  /// Whole decoded error body (carries extras such as `devCode`).
  final Map<String, Object?> body;

  const ApiException(
    this.message, {
    this.status,
    this.code,
    this.network = false,
    this.body = const {},
  });

  /// An admin suspended this account (`403 account_suspended`).
  bool get isAccountSuspended =>
      status == 403 && code == ErrorCopy.accountSuspendedCode;

  /// An admin turned AI off for this account (`403 ai_blocked`).
  bool get isAiBlocked => status == 403 && code == ErrorCopy.aiBlockedCode;

  /// One-time code the server returns only in local development.
  String? get devCode => body['devCode'] as String?;

  @override
  String toString() => 'ApiException($status, $code): $message';
}

/// Where the sign-in tokens live between launches.
abstract class TokenStore {
  Future<({String access, String refresh})?> read();
  Future<void> write(String access, String refresh);
  Future<void> clear();
}

/// Tokens in app preferences. Fine for development; move to the platform
/// keychain (flutter_secure_storage) before shipping.
class PrefsTokenStore implements TokenStore {
  static const _access = 'api_access_v1';
  static const _refresh = 'api_refresh_v1';

  @override
  Future<({String access, String refresh})?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final a = prefs.getString(_access);
    final r = prefs.getString(_refresh);
    return a == null || r == null ? null : (access: a, refresh: r);
  }

  @override
  Future<void> write(String access, String refresh) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_access, access);
    await prefs.setString(_refresh, refresh);
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_access);
    await prefs.remove(_refresh);
  }
}

class MemoryTokenStore implements TokenStore {
  ({String access, String refresh})? _tokens;

  @override
  Future<({String access, String refresh})?> read() async => _tokens;

  @override
  Future<void> write(String access, String refresh) async =>
      _tokens = (access: access, refresh: refresh);

  @override
  Future<void> clear() async => _tokens = null;
}

/// Thin JSON client for the StudyBuddy API. Attaches the bearer token and, on a
/// 401, silently trades the refresh token for a new pair and retries once.
class ApiClient {
  ApiClient({String? baseUrl, http.Client? client, TokenStore? tokenStore})
    : baseUrl = _trimSlash(baseUrl ?? defaultBaseUrl()),
      _http = client ?? http.Client(),
      _store = tokenStore ?? PrefsTokenStore();

  /// Override at build time: `--dart-define=API_BASE_URL=https://api.example.com`.
  static const _configured = String.fromEnvironment('API_BASE_URL');

  static String defaultBaseUrl() {
    if (_configured.isNotEmpty) return _configured;
    // The Android emulator reaches the host machine through 10.0.2.2.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:4000';
    }
    return 'http://localhost:4000';
  }

  static String _trimSlash(String s) =>
      s.endsWith('/') ? s.substring(0, s.length - 1) : s;

  final String baseUrl;
  final http.Client _http;
  final TokenStore _store;

  static const _timeout = Duration(seconds: 25);

  String? _access;
  String? _refresh;
  Future<bool>? _refreshing;

  /// Called when the refresh token is rejected and the user must sign in again.
  VoidCallback? onSessionExpired;

  /// Called (instead of [onSessionExpired]) when the server answers
  /// `account_suspended` to a signed-in session, which is ended locally.
  VoidCallback? onAccountSuspended;

  void _sessionEnded(ApiException e) {
    final suspended = e.isAccountSuspended ? onAccountSuspended : null;
    (suspended ?? onSessionExpired)?.call();
  }

  bool get hasSession => _refresh != null;

  /// Loads tokens saved by an earlier launch.
  Future<bool> restore() async {
    try {
      final saved = await _store.read();
      _access = saved?.access;
      _refresh = saved?.refresh;
    } catch (_) {
      _access = _refresh = null;
    }
    return hasSession;
  }

  Future<void> setSession(String access, String refresh) async {
    _access = access;
    _refresh = refresh;
    try {
      await _store.write(access, refresh);
    } catch (_) {
      // Session still works for this launch.
    }
  }

  Future<void> clearSession() async {
    _access = _refresh = null;
    try {
      await _store.clear();
    } catch (_) {}
  }

  /// Ends the session locally right away, then revokes the refresh token.
  Future<void> logout() async {
    final token = _refresh;
    await clearSession();
    if (token == null) return;
    try {
      await _send(
        'POST',
        '/api/auth/logout',
        body: {'refreshToken': token},
        auth: false,
      );
    } on ApiException {
      // The token simply expires on its own if the server was unreachable.
    }
  }

  Future<Map<String, Object?>> get(String path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  Future<Map<String, Object?>> post(
    String path, [
    Object? body,
    bool auth = true,
  ]) => _send('POST', path, body: body, auth: auth);

  /// A POST that may legitimately take long (AI calls), with its own timeout.
  Future<Map<String, Object?>> postSlow(
    String path,
    Object? body, {
    required Duration timeout,
  }) => _send('POST', path, body: body, timeout: timeout);

  Future<Map<String, Object?>> put(String path, Object? body) =>
      _send('PUT', path, body: body);

  Future<Map<String, Object?>> patch(String path, Object? body) =>
      _send('PATCH', path, body: body);

  Future<Map<String, Object?>> delete(
    String path, {
    Map<String, String>? query,
    Object? body,
  }) => _send('DELETE', path, query: query, body: body);

  /// Downloads a binary resource (e.g. a profile picture).
  Future<Uint8List> getBytes(String path) async {
    final out = await _send('GET', path, wantBytes: true);
    return out['bytes']! as Uint8List;
  }

  /// Uploads a binary body as-is (e.g. a profile picture).
  Future<Map<String, Object?>> putBytes(String path, Uint8List bytes) =>
      _send('PUT', path, rawBody: bytes);

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    Object? body,
    Uint8List? rawBody,
    bool wantBytes = false,
    Map<String, String>? query,
    bool auth = true,
    bool retried = false,
    Duration? timeout,
  }) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final request = http.Request(method, uri)
      ..headers['Accept'] = wantBytes ? '*/*' : 'application/json';
    if (rawBody != null) {
      request.headers['Content-Type'] = 'application/octet-stream';
      request.bodyBytes = rawBody;
    } else if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    if (auth && _access != null) {
      request.headers['Authorization'] = 'Bearer $_access';
    }

    http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(timeout ?? _timeout),
      );
    } on TimeoutException {
      throw const ApiException(
        'The server took too long to respond. Try again.',
        network: true,
      );
    } catch (_) {
      throw const ApiException(
        'Can’t reach the server. Check your connection and try again.',
        network: true,
      );
    }

    final ok = response.statusCode >= 200 && response.statusCode < 300;
    if (ok && wantBytes) return {'bytes': response.bodyBytes};
    final decoded = _decode(response);
    if (ok) return decoded;

    if (response.statusCode == 401 && auth && !retried && _refresh != null) {
      if (await _refreshTokens()) {
        return _send(
          method,
          path,
          body: body,
          rawBody: rawBody,
          wantBytes: wantBytes,
          query: query,
          auth: auth,
          retried: true,
          timeout: timeout,
        );
      }
    }
    final error = decoded['error'];
    final err = error is Map ? error : const {};
    final code = err['code'] as String?;
    final failure = ApiException(
      (response.statusCode == 403 ? ErrorCopy.forCode(code) : null) ??
          (err['message'] as String?) ??
          'Request failed (${response.statusCode}).',
      status: response.statusCode,
      code: code,
      body: decoded,
    );
    // A suspended account cannot keep a session: sign out locally.
    if (failure.isAccountSuspended && auth && _refresh != null) {
      await clearSession();
      _sessionEnded(failure);
    }
    throw failure;
  }

  Map<String, Object?> _decode(http.Response r) {
    if (r.bodyBytes.isEmpty) return const {};
    try {
      final v = jsonDecode(utf8.decode(r.bodyBytes));
      return v is Map ? v.cast<String, Object?>() : {'data': v};
    } catch (_) {
      return const {};
    }
  }

  /// Single-flight: concurrent 401s share one refresh call.
  Future<bool> _refreshTokens() =>
      _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<bool> _doRefresh() async {
    final token = _refresh;
    if (token == null) return false;
    try {
      final out = await _send(
        'POST',
        '/api/auth/refresh',
        body: {'refreshToken': token},
        auth: false,
      );
      await setSession(
        out['accessToken']! as String,
        out['refreshToken']! as String,
      );
      return true;
    } on ApiException catch (e) {
      // Offline is not a reason to sign the user out; a rejected token is.
      if (!e.network &&
          (e.status == 401 || e.status == 400 || e.isAccountSuspended)) {
        await clearSession();
        _sessionEnded(e);
      }
      return false;
    }
  }

  void dispose() => _http.close();
}
