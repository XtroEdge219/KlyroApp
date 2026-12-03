import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

/// Why Sign in with Apple couldn't produce a credential. [message] is safe to show.
class AppleAuthException implements Exception {
  final String message;
  const AppleAuthException(this.message);

  @override
  String toString() => message;
}

/// What Apple vouched for: an identity token the StudyBuddy server verifies,
/// the raw nonce it was bound to, and the name (only sent the first time).
class AppleCredential {
  final String identityToken;
  final String nonce;
  final String? name;
  const AppleCredential(this.identityToken, this.nonce, {this.name});
}

/// Swappable so tests don't need Apple.
abstract class AppleAuth {
  static AppleAuth instance = PlatformAppleAuth();

  /// Whether this device can show Apple's sign-in sheet (iPhone, iPad, Mac).
  Future<bool> isAvailable();

  /// Shows the sheet. Null when the user cancels. Throws [AppleAuthException].
  Future<AppleCredential?> authenticate();
}

class PlatformAppleAuth implements AppleAuth {
  static bool get _platformOk =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  @override
  Future<bool> isAvailable() async {
    if (!_platformOk) return false;
    try {
      return await SignInWithApple.isAvailable();
    } catch (_) {
      return false;
    }
  }

  /// A random string Apple echoes back (hashed) inside the token, so a captured
  /// token can't be replayed against us.
  static String newNonce() {
    final random = Random.secure();
    return base64UrlEncode(List.generate(24, (_) => random.nextInt(256)));
  }

  @override
  Future<AppleCredential?> authenticate() async {
    final nonce = newNonce();
    try {
      final c = await SignInWithApple.getAppleIDCredential(
        scopes: const [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: sha256.convert(utf8.encode(nonce)).toString(),
      );
      final token = c.identityToken;
      if (token == null) {
        throw const AppleAuthException(
          'Apple didn’t return a sign-in token. Try again.',
        );
      }
      final name = [
        c.givenName,
        c.familyName,
      ].whereType<String>().where((s) => s.trim().isNotEmpty).join(' ');
      return AppleCredential(
        token,
        nonce,
        name: name.isEmpty ? null : name,
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) return null;
      throw const AppleAuthException(
        'Apple couldn’t sign you in. Try again in a moment.',
      );
    } on AppleAuthException {
      rethrow;
    } catch (_) {
      throw const AppleAuthException(
        'Apple couldn’t sign you in. Try again in a moment.',
      );
    }
  }
}
