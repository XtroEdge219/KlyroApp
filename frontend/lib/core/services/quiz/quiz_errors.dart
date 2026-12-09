/// Everything that can go wrong between "user picked a file" and "quiz is
/// ready". Each carries a message that is safe to show to the user as-is.
enum QuizErrorKind {
  invalidFile,
  protectedPdf,
  corruptPdf,
  noText,
  ocrFailed,
  aiNotConfigured,
  aiFailed,

  /// An admin turned AI off for the account; retrying can never help.
  aiBlocked,
  generationFailed,
  cancelled,
}

class QuizException implements Exception {
  final QuizErrorKind kind;
  final String message;

  /// Whether trying the same request again might succeed (network blips,
  /// rate limits) as opposed to needing different input.
  final bool retryable;

  const QuizException(this.kind, this.message, {this.retryable = false});

  @override
  String toString() => 'QuizException(${kind.name}): $message';
}

/// Cooperative cancellation for the generation pipeline.
class QuizCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;

  void throwIfCancelled() {
    if (_cancelled) {
      throw const QuizException(QuizErrorKind.cancelled, 'Cancelled');
    }
  }
}
