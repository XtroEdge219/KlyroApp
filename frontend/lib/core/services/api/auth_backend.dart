import '../../../models/models.dart';
import 'api_client.dart';
import 'codec.dart';

/// What the sign-in / sign-up / reset screens talk to. [RemoteAuthBackend] uses
/// the StudyBuddy API; [DemoAuthBackend] keeps the old "anything works" demo so
/// tests and the screen catalog run without a server.
abstract class AuthBackend {
  /// True when accounts are real and data is stored on the server.
  bool get isRemote;

  /// Returns the account's profile. Throws [ApiException]
  /// (`email_not_verified` when the address still needs its code).
  Future<UserProfile?> signIn(String email, String password);

  /// Creates the account and emails a code. Returns the code only when the
  /// server is running in local development without SMTP.
  Future<String?> signUp({
    required String name,
    required String email,
    required String password,
    required UserRole role,
  });

  /// Confirms the sign-up code. Signs the user in and returns their profile.
  Future<UserProfile?> verifyEmail(String email, String code);

  /// Signs in with a Google ID token (verified by the server), creating the
  /// account when [role] is given and none exists. Throws [ApiException] with
  /// code `role_required` (body carries `email` / `name`) when the address is
  /// new and no [role] was sent.
  Future<UserProfile?> signInWithGoogle(String idToken, {UserRole? role});

  /// Same flow for Sign in with Apple: the server checks the identity token
  /// against Apple's keys and [nonce]. [name] is only known on the first sign-in.
  Future<UserProfile?> signInWithApple(
    String identityToken,
    String nonce, {
    String? name,
    UserRole? role,
  });

  Future<String?> resendCode(String email, {required bool forReset});

  Future<String?> forgotPassword(String email);

  /// Returns a short-lived token that [resetPassword] accepts.
  Future<String> verifyResetCode(String email, String code);

  Future<void> resetPassword(String resetToken, String newPassword);
}

class DemoAuthBackend implements AuthBackend {
  const DemoAuthBackend();

  static Future<void> _pause() =>
      Future<void>.delayed(const Duration(milliseconds: 700));

  @override
  bool get isRemote => false;

  @override
  Future<UserProfile?> signIn(String email, String password) async {
    await _pause();
    return null;
  }

  @override
  Future<String?> signUp({
    required String name,
    required String email,
    required String password,
    required UserRole role,
  }) async {
    await _pause();
    return null;
  }

  @override
  Future<UserProfile?> verifyEmail(String email, String code) async {
    await _pause();
    return null;
  }

  @override
  Future<UserProfile?> signInWithGoogle(
    String idToken, {
    UserRole? role,
  }) async {
    await _pause();
    return null;
  }

  @override
  Future<UserProfile?> signInWithApple(
    String identityToken,
    String nonce, {
    String? name,
    UserRole? role,
  }) async {
    await _pause();
    return null;
  }

  @override
  Future<String?> resendCode(String email, {required bool forReset}) async =>
      null;

  @override
  Future<String?> forgotPassword(String email) async {
    await _pause();
    return null;
  }

  @override
  Future<String> verifyResetCode(String email, String code) async {
    await _pause();
    return 'demo';
  }

  @override
  Future<void> resetPassword(String resetToken, String newPassword) => _pause();
}

class RemoteAuthBackend implements AuthBackend {
  RemoteAuthBackend(this.api);
  final ApiClient api;

  @override
  bool get isRemote => true;

  Future<UserProfile> _startSession(Json out) async {
    await api.setSession(
      out['accessToken']! as String,
      out['refreshToken']! as String,
    );
    return userFromApi((out['user']! as Map).cast<String, Object?>());
  }

  @override
  Future<UserProfile?> signIn(String email, String password) async =>
      _startSession(
        await api.post('/api/auth/login', {
          'email': email,
          'password': password,
        }, false),
      );

  @override
  Future<String?> signUp({
    required String name,
    required String email,
    required String password,
    required UserRole role,
  }) async {
    final out = await api.post('/api/auth/register', {
      'name': name,
      'email': email,
      'password': password,
      'role': role.name,
    }, false);
    return out['devCode'] as String?;
  }

  @override
  Future<UserProfile?> verifyEmail(String email, String code) async =>
      _startSession(
        await api.post('/api/auth/verify-email', {
          'email': email,
          'code': code,
        }, false),
      );

  @override
  Future<UserProfile?> signInWithGoogle(
    String idToken, {
    UserRole? role,
  }) async => _startSession(
    await api.post('/api/auth/google', {
      'idToken': idToken,
      if (role != null) 'role': role.name,
    }, false),
  );

  @override
  Future<UserProfile?> signInWithApple(
    String identityToken,
    String nonce, {
    String? name,
    UserRole? role,
  }) async => _startSession(
    await api.post('/api/auth/apple', {
      'identityToken': identityToken,
      'nonce': nonce,
      'name': ?name,
      if (role != null) 'role': role.name,
    }, false),
  );

  @override
  Future<String?> resendCode(String email, {required bool forReset}) async {
    final out = await api.post('/api/auth/resend', {
      'email': email,
      'purpose': forReset ? 'reset_password' : 'verify_email',
    }, false);
    return out['devCode'] as String?;
  }

  @override
  Future<String?> forgotPassword(String email) async {
    final out = await api.post('/api/auth/forgot', {'email': email}, false);
    return out['devCode'] as String?;
  }

  @override
  Future<String> verifyResetCode(String email, String code) async {
    final out = await api.post('/api/auth/verify-reset', {
      'email': email,
      'code': code,
    }, false);
    return out['resetToken']! as String;
  }

  @override
  Future<void> resetPassword(String resetToken, String newPassword) async {
    await api.post('/api/auth/reset', {
      'resetToken': resetToken,
      'password': newPassword,
    }, false);
  }
}
