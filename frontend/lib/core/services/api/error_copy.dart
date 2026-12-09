/// User-facing wording for server error codes that need friendlier text than
/// the raw API message. One place for the strings: [ApiClient] applies
/// [ErrorCopy.forCode] to every failed call, so sign-in, token refresh and all
/// AI screens show the same copy.
abstract final class ErrorCopy {
  static const supportEmail = 'support@studybuddy.app';

  /// `403 account_suspended`: an admin suspended the account.
  static const accountSuspendedCode = 'account_suspended';
  static const accountSuspendedTitle = 'Account suspended';
  static const accountSuspendedMessage =
      "Your StudyBuddy account has been suspended, so you can't sign in right "
      'now. If you think this is a mistake, contact support at $supportEmail.';

  /// `403 ai_blocked`: an admin turned AI off for this account.
  static const aiBlockedCode = 'ai_blocked';
  static const aiBlockedMessage =
      'AI features are turned off for your account. Contact support at '
      '$supportEmail if you need them back.';

  /// The friendly message for a server [code], or null when the server's own
  /// message should be shown.
  static String? forCode(String? code) => switch (code) {
    accountSuspendedCode => accountSuspendedMessage,
    aiBlockedCode => aiBlockedMessage,
    _ => null,
  };
}
