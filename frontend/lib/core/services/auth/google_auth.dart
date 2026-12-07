import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Why Google sign-in couldn't produce a token. [message] is safe to show.
class GoogleAuthException implements Exception {
  final String message;
  const GoogleAuthException(this.message);

  @override
  String toString() => message;
}

/// Gets a Google ID token for the account the user picks; the StudyBuddy server
/// verifies it. Swappable so tests don't need Google.
///
/// Build-time configuration (`--dart-define`):
///  * `GOOGLE_CLIENT_ID`     – the *Web* OAuth client id. Used by the web build and as the
///                             server client id on Android / iOS, so the token's audience is
///                             the same everywhere. Also goes in the backend's GOOGLE_CLIENT_IDS.
///  * `GOOGLE_IOS_CLIENT_ID` – the iOS OAuth client id (iOS builds only).
abstract class GoogleAuth {
  static GoogleAuth instance = PlatformGoogleAuth();

  /// False when this build has no client id, so the button can't work.
  bool get isConfigured;

  /// True on web, where Google only allows its own rendered button: the
  /// token then arrives on [idTokens] instead of from [authenticate].
  bool get usesRenderedButton;

  /// Tokens produced by Google's rendered button (web). Never fires elsewhere.
  Stream<String> get idTokens;

  /// Loads Google's SDK. Call before showing the rendered button.
  Future<void> prepare();

  /// Shows the account chooser. Null when the user cancels.
  /// Throws [GoogleAuthException].
  Future<String?> authenticate();
}

class PlatformGoogleAuth implements GoogleAuth {
  static const _webClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');
  static const _iosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

  final StreamController<String> _tokens = StreamController<String>.broadcast();
  Future<void>? _init;

  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get isConfigured =>
      _webClientId.isNotEmpty && (!_isIos || _iosClientId.isNotEmpty);

  @override
  bool get usesRenderedButton => kIsWeb;

  @override
  Stream<String> get idTokens => _tokens.stream;

  @override
  Future<void> prepare() => _init ??= _initialize().catchError((Object e) {
    _init = null; // let the next tap try again
    throw GoogleAuthException(_describe(e));
  });

  Future<void> _initialize() async {
    final google = GoogleSignIn.instance;
    await google.initialize(
      clientId: kIsWeb
          ? _webClientId
          : _isIos
          ? _iosClientId
          : null,
      // Not supported on web, where the client id above is already the audience.
      serverClientId: kIsWeb ? null : _webClientId,
    );
    if (kIsWeb) {
      google.authenticationEvents.listen(
        (event) {
          if (event is! GoogleSignInAuthenticationEventSignIn) return;
          final token = event.user.authentication.idToken;
          if (token != null) _tokens.add(token);
          // The app only needs the token; forget the Google session so the next
          // sign-in shows the chooser again (shared devices).
          unawaited(google.signOut().catchError((Object _) {}));
        },
        onError: (Object e) =>
            _tokens.addError(GoogleAuthException(_describe(e))),
      );
    }
  }

  @override
  Future<String?> authenticate() async {
    if (!isConfigured) {
      throw const GoogleAuthException(
        'Google sign-in isn’t set up in this build yet.',
      );
    }
    await prepare();
    final google = GoogleSignIn.instance;
    try {
      final account = await google.authenticate();
      final token = account.authentication.idToken;
      unawaited(google.signOut().catchError((Object _) {}));
      if (token == null) {
        throw const GoogleAuthException(
          'Google didn’t return a sign-in token. Try again.',
        );
      }
      return token;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      throw GoogleAuthException(_describe(e));
    }
  }

  static String _describe(Object e) {
    if (e is GoogleAuthException) return e.message;
    if (e is GoogleSignInException) {
      switch (e.code) {
        case GoogleSignInExceptionCode.canceled:
          return 'Sign-in was cancelled.';
        case GoogleSignInExceptionCode.interrupted:
          return 'Sign-in was interrupted. Try again.';
        case GoogleSignInExceptionCode.uiUnavailable:
          return 'Google sign-in couldn’t open. Try again in a moment.';
        case GoogleSignInExceptionCode.clientConfigurationError:
        case GoogleSignInExceptionCode.providerConfigurationError:
          debugPrint('Google sign-in misconfigured: ${e.description}');
          return 'Google sign-in isn’t set up correctly in this build.';
        case GoogleSignInExceptionCode.userMismatch:
          return 'That Google account doesn’t match the one signed in. Try again.';
        case GoogleSignInExceptionCode.unknownError:
          debugPrint('Google sign-in failed: $e');
          // Android reports "no credential" both when the phone has no Google
          // account and when the build's package + SHA-1 isn't registered.
          if ((e.description ?? '').contains('No credential')) {
            return 'No Google account was available on this device. Add one in '
                'Settings and try again, or use your email and password.';
          }
          return 'Google sign-in didn’t finish. Try again, or use your email and password.';
      }
    }
    debugPrint('Google sign-in failed: $e');
    return 'Couldn’t reach Google. Check your connection and try again.';
  }
}
