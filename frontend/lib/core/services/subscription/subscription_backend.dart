import '../api/api_client.dart';
import 'plan_catalog.dart';
import 'subscription_models.dart';

/// The plan or monthly allowance does not cover what was asked for.
class PlanLimitException implements Exception {
  final String message;

  /// `plan_limit` (a feature/size cap) or `quota_exceeded` (monthly allowance).
  final String code;

  const PlanLimitException(this.message, {this.code = 'plan_limit'});

  bool get quota => code == 'quota_exceeded';

  @override
  String toString() => 'PlanLimitException($code): $message';
}

/// A started AI generation that counts against the monthly allowance until it
/// finishes or is [SubscriptionBackend.release]d.
class GenerationTicket {
  final String id;
  const GenerationTicket(this.id);
}

class UploadSpec {
  final bool isPdf;
  final int bytes;
  const UploadSpec({required this.isPdf, required this.bytes});
}

/// What the server answered when asked to start a card checkout: either a page
/// to send the user to, or (for someone already paying by card) the plan was
/// switched on the spot and [info] is the new state.
class CardCheckout {
  final Uri? url;
  final String? sessionId;
  final SubscriptionInfo? info;
  const CardCheckout({this.url, this.sessionId, this.info});
}

/// The state after looking at a checkout the user may have just paid for.
class CardCheckoutResult {
  final SubscriptionInfo info;

  /// `complete` (paid), `open` (not paid yet) or `expired`.
  final String status;
  const CardCheckoutResult(this.info, this.status);
  bool get paid => status == 'complete';
}

/// Where subscription state lives and who is allowed to change it.
abstract class SubscriptionBackend {
  /// Whether purchases can be verified (needs the server).
  bool get canVerifyPurchases;

  Future<SubscriptionInfo> fetch();
  Future<SubscriptionInfo> startTrial();
  Future<SubscriptionInfo> cancelTrial();

  /// Sends a StoreKit-signed transaction to be verified and applied.
  Future<SubscriptionInfo> verify(String signedTransaction);

  /// Sends every signed transaction the device currently holds.
  Future<SubscriptionInfo> restore(List<String> signedTransactions);

  /// Starts a card payment (or switches the plan of a card subscriber).
  /// [returnUrl] is where the browser comes back to (web only).
  Future<CardCheckout> cardCheckout(
    PlanId plan,
    BillingPeriod period, {
    String? returnUrl,
  });

  /// Asks the server to look at a checkout session and unlock the plan if paid.
  Future<CardCheckoutResult> cardConfirm(String sessionId);

  /// Stops (or restarts) renewal of a card subscription; access continues to
  /// the end of the paid period.
  Future<SubscriptionInfo> cardSetRenewal(bool renew);

  /// A page where the card and invoices are managed.
  Future<Uri> cardPortal({String? returnUrl});

  /// Checks the request against the plan and counts it. Throws
  /// [PlanLimitException] when it is not allowed.
  ///
  /// [questionSet]: MCQ + short + long questions whose number follows the
  /// material, so the per-quiz question cap does not apply; it still counts
  /// as one generation. Topic-based sets (teachers) carry no files.
  Future<GenerationTicket> reserve({
    required int questionCount,
    required int difficulty,
    required List<UploadSpec> files,
    bool regenerate = false,
    bool questionSet = false,
  });

  Future<void> release(GenerationTicket ticket);
}

/// The real thing: the StudyBuddy server decides, Apple's signature proves
/// purchases.
class RemoteSubscriptionBackend implements SubscriptionBackend {
  final ApiClient api;
  RemoteSubscriptionBackend(this.api);

  @override
  bool get canVerifyPurchases => true;

  SubscriptionInfo _info(Map<String, Object?> json) =>
      SubscriptionInfo.fromJson(json, received: DateTime.now());

  @override
  Future<SubscriptionInfo> fetch() async =>
      _info(await api.get('/api/subscription'));

  @override
  Future<SubscriptionInfo> startTrial() async =>
      _info(await api.post('/api/subscription/trial'));

  @override
  Future<SubscriptionInfo> cancelTrial() async =>
      _info(await api.post('/api/subscription/trial/cancel'));

  @override
  Future<SubscriptionInfo> verify(String signedTransaction) async => _info(
    await api.post('/api/subscription/apple/verify', {
      'signedTransaction': signedTransaction,
    }),
  );

  @override
  Future<SubscriptionInfo> restore(List<String> signedTransactions) async =>
      _info(
        await api.post('/api/subscription/apple/restore', {
          'signedTransactions': signedTransactions,
        }),
      );

  @override
  Future<CardCheckout> cardCheckout(
    PlanId plan,
    BillingPeriod period, {
    String? returnUrl,
  }) async {
    final out = await api.post('/api/subscription/stripe/checkout', {
      'plan': plan.name,
      'billing': period.name,
      if (returnUrl != null) 'returnUrl': returnUrl,
    });
    if (out['updated'] == true) return CardCheckout(info: _info(out));
    final url = Uri.tryParse(out['url'] as String? ?? '');
    final id = out['sessionId'] as String?;
    if (url == null || id == null) {
      throw const ApiException('The payment page could not be opened.');
    }
    return CardCheckout(url: url, sessionId: id);
  }

  @override
  Future<CardCheckoutResult> cardConfirm(String sessionId) async {
    final out = await api.post('/api/subscription/stripe/confirm', {
      'sessionId': sessionId,
    });
    return CardCheckoutResult(_info(out), out['checkout'] as String? ?? 'open');
  }

  @override
  Future<SubscriptionInfo> cardSetRenewal(bool renew) async => _info(
    await api.post(
      renew
          ? '/api/subscription/stripe/resume'
          : '/api/subscription/stripe/cancel',
    ),
  );

  @override
  Future<Uri> cardPortal({String? returnUrl}) async {
    final out = await api.post('/api/subscription/stripe/portal', {
      if (returnUrl != null) 'returnUrl': returnUrl,
    });
    final url = Uri.tryParse(out['url'] as String? ?? '');
    if (url == null) {
      throw const ApiException('The billing page could not be opened.');
    }
    return url;
  }

  @override
  Future<GenerationTicket> reserve({
    required int questionCount,
    required int difficulty,
    required List<UploadSpec> files,
    bool regenerate = false,
    bool questionSet = false,
  }) async {
    try {
      final out = await api.post('/api/subscription/usage/reserve', {
        if (questionSet) 'kind': 'set',
        'questionCount': questionCount,
        'difficulty': difficulty,
        'files': [
          for (final f in files)
            {'kind': f.isPdf ? 'pdf' : 'image', 'bytes': f.bytes},
        ],
        if (regenerate) 'regenerate': true,
      });
      return GenerationTicket(out['reservationId']! as String);
    } on ApiException catch (e) {
      if (e.status == 402) {
        throw PlanLimitException(e.message, code: e.code ?? 'plan_limit');
      }
      rethrow;
    }
  }

  @override
  Future<void> release(GenerationTicket ticket) async {
    try {
      await api.post('/api/subscription/usage/${ticket.id}/release');
    } on ApiException {
      // Best effort: an unreleased reservation only costs one generation.
    }
  }
}

/// Offline/demo mode (no server): keeps the trial and the monthly count in
/// memory so the app is usable and testable without a backend. It cannot
/// verify purchases, so none can be made.
class LocalSubscriptionBackend implements SubscriptionBackend {
  LocalSubscriptionBackend({DateTime Function()? clock, PlanId? preview})
    : _clock = clock ?? DateTime.now,
      // ignore: prefer_initializing_formals
      _preview = preview;

  final DateTime Function() _clock;

  /// Pretends the account is already on [PlanId] — for tests and screenshots
  /// only; never wired up in the shipped app.
  final PlanId? _preview;

  DateTime? _trialStart;
  DateTime? _trialEnd;
  int _used = 0;
  final Set<String> _open = {};
  int _ticket = 0;

  @override
  bool get canVerifyPurchases => false;

  SubscriptionInfo _view() {
    final now = _clock().toUtc();
    // A trial plan of Free means the trial is switched off, like on the server.
    final onTrial =
        kTrialPlan.isPaid && _trialEnd != null && _trialEnd!.isAfter(now);
    final preview = _preview;
    final plan = preview ?? (onTrial ? kTrialPlan : PlanId.free);
    final limits = limitsFor(plan);
    final next = DateTime.utc(now.year, now.month + 1);
    return SubscriptionInfo.fromJson({
      'plan': plan.name,
      'status': preview != null && preview.isPaid
          ? 'active'
          : onTrial
          ? 'trial'
          : 'free',
      'limits': limits.toJson(),
      'usage': {
        'used': _used,
        'limit': limits.aiQuizzesPerMonth,
        'resetsAt': next.toIso8601String(),
      },
      'subscription': {
        'plan': preview != null && preview.isPaid ? preview.name : null,
        'autoRenew': preview != null && preview.isPaid,
        // No end date: a preview never lapses, so no expiry timer is armed.
        'expiresAt': null,
      },
      'trial': {
        'eligible': kTrialPlan.isPaid && _trialStart == null && preview == null,
        'startedAt': _trialStart?.toIso8601String(),
        'endsAt': _trialEnd?.toIso8601String(),
        'days': kTrialDays,
      },
      'serverTime': now.toIso8601String(),
    }, received: now);
  }

  @override
  Future<SubscriptionInfo> fetch() async => _view();

  @override
  Future<SubscriptionInfo> startTrial() async {
    if (!kTrialPlan.isPaid) {
      throw const ApiException(
        'There is no free trial right now.',
        status: 409,
        code: 'trial_not_eligible',
      );
    }
    if (_trialStart != null || _preview != null) {
      throw const ApiException(
        'You have already used your free trial.',
        status: 409,
        code: 'trial_not_eligible',
      );
    }
    _trialStart = _clock().toUtc();
    _trialEnd = _trialStart!.add(Duration(days: kTrialDays));
    return _view();
  }

  @override
  Future<SubscriptionInfo> cancelTrial() async {
    _trialEnd = _clock().toUtc();
    return _view();
  }

  @override
  Future<SubscriptionInfo> verify(String signedTransaction) =>
      throw const ApiException(
        'Purchases need a StudyBuddy account.',
        status: 400,
        code: 'purchases_unavailable',
      );

  @override
  Future<SubscriptionInfo> restore(List<String> signedTransactions) =>
      verify('');

  static const _noCards = ApiException(
    'Card payments need a StudyBuddy account.',
    status: 400,
    code: 'purchases_unavailable',
  );

  @override
  Future<CardCheckout> cardCheckout(
    PlanId plan,
    BillingPeriod period, {
    String? returnUrl,
  }) => throw _noCards;

  @override
  Future<CardCheckoutResult> cardConfirm(String sessionId) => throw _noCards;

  @override
  Future<SubscriptionInfo> cardSetRenewal(bool renew) => throw _noCards;

  @override
  Future<Uri> cardPortal({String? returnUrl}) => throw _noCards;

  @override
  Future<GenerationTicket> reserve({
    required int questionCount,
    required int difficulty,
    required List<UploadSpec> files,
    bool regenerate = false,
    bool questionSet = false,
  }) async {
    final limits = _view().limits;
    PlanLimitException cap(String m) => PlanLimitException(m);
    if (!questionSet && questionCount > limits.maxQuestionsPerQuiz) {
      throw cap(
        'Your plan allows up to ${limits.maxQuestionsPerQuiz} questions per quiz.',
      );
    }
    if (difficulty == 3 && !limits.hardDifficulty) {
      throw cap('Hard difficulty is available on a higher plan.');
    }
    if (regenerate && !limits.canRegenerate) {
      throw cap(
        'Generating new questions from the same material is available on a higher plan.',
      );
    }
    if (files.length > limits.maxFilesPerQuiz) {
      throw cap('Your plan allows ${limits.maxFilesPerQuiz} file(s) per quiz.');
    }
    for (final f in files) {
      final max = f.isPdf ? limits.maxPdfBytes : limits.maxImageBytes;
      if (f.bytes > max) throw cap('A file is larger than your plan allows.');
    }
    if (_used >= limits.aiQuizzesPerMonth) {
      throw const PlanLimitException(
        'You have used this month’s AI quizzes on your plan.',
        code: 'quota_exceeded',
      );
    }
    _used++;
    final id = 'local-${_ticket++}';
    _open.add(id);
    return GenerationTicket(id);
  }

  @override
  Future<void> release(GenerationTicket ticket) async {
    if (_open.remove(ticket.id) && _used > 0) _used--;
  }
}
