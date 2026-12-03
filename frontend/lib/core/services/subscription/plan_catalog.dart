/// The plans StudyBuddy sells and what each one allows.
///
/// This mirrors `backend/src/plans.json`, the server's built-in defaults. A test
/// keeps the two identical. Admins can change prices, limits and product ids
/// from the admin panel; the server sends the result with every subscription
/// response and [applyServerCatalog] adopts it, so those changes never need an
/// app update. Plans themselves (names, order) are fixed by [PlanId].
enum PlanId {
  free,
  pro,
  max;

  static PlanId parse(Object? v) =>
      PlanId.values.firstWhere((p) => p.name == v, orElse: () => PlanId.free);

  int get rank => index;
  bool get isPaid => this != PlanId.free;
  String get label => switch (this) {
    PlanId.free => 'Free',
    PlanId.pro => 'Pro',
    PlanId.max => 'Max',
  };
}

class PlanLimits {
  final int aiQuizzesPerMonth;

  /// Every AI call (chat, scan, solver, quiz steps) counts, over a rolling day.
  final int aiRequestsPerDay;
  final int maxQuestionsPerQuiz;
  final int maxFilesPerQuiz;
  final int maxPdfMb;
  final int maxImageMb;
  final int maxContextChars;
  final bool hardDifficulty;
  final bool canRegenerate;
  final int maxSavedQuizzes;
  final int maxLibraryDocs;
  final bool adFree;
  final bool priorityAi;

  const PlanLimits({
    required this.aiQuizzesPerMonth,
    required this.aiRequestsPerDay,
    required this.maxQuestionsPerQuiz,
    required this.maxFilesPerQuiz,
    required this.maxPdfMb,
    required this.maxImageMb,
    required this.maxContextChars,
    required this.hardDifficulty,
    required this.canRegenerate,
    required this.maxSavedQuizzes,
    required this.maxLibraryDocs,
    required this.adFree,
    required this.priorityAi,
  });

  factory PlanLimits.fromJson(Object? json, PlanLimits fallback) {
    if (json is! Map) return fallback;
    int n(String k, int d) => json[k] is num ? (json[k] as num).toInt() : d;
    bool b(String k, bool d) => json[k] is bool ? json[k] as bool : d;
    return PlanLimits(
      aiQuizzesPerMonth: n('aiQuizzesPerMonth', fallback.aiQuizzesPerMonth),
      aiRequestsPerDay: n('aiRequestsPerDay', fallback.aiRequestsPerDay),
      maxQuestionsPerQuiz: n(
        'maxQuestionsPerQuiz',
        fallback.maxQuestionsPerQuiz,
      ),
      maxFilesPerQuiz: n('maxFilesPerQuiz', fallback.maxFilesPerQuiz),
      maxPdfMb: n('maxPdfMb', fallback.maxPdfMb),
      maxImageMb: n('maxImageMb', fallback.maxImageMb),
      maxContextChars: n('maxContextChars', fallback.maxContextChars),
      hardDifficulty: b('maxHardDifficulty', fallback.hardDifficulty),
      canRegenerate: b('canRegenerate', fallback.canRegenerate),
      maxSavedQuizzes: n('maxSavedQuizzes', fallback.maxSavedQuizzes),
      maxLibraryDocs: n('maxLibraryDocs', fallback.maxLibraryDocs),
      adFree: b('adFree', fallback.adFree),
      priorityAi: b('priorityAi', fallback.priorityAi),
    );
  }

  /// Same keys as the server's `plans.json`.
  Map<String, Object> toJson() => {
    'aiQuizzesPerMonth': aiQuizzesPerMonth,
    'aiRequestsPerDay': aiRequestsPerDay,
    'maxQuestionsPerQuiz': maxQuestionsPerQuiz,
    'maxFilesPerQuiz': maxFilesPerQuiz,
    'maxPdfMb': maxPdfMb,
    'maxImageMb': maxImageMb,
    'maxContextChars': maxContextChars,
    'maxHardDifficulty': hardDifficulty,
    'canRegenerate': canRegenerate,
    'maxSavedQuizzes': maxSavedQuizzes,
    'maxLibraryDocs': maxLibraryDocs,
    'adFree': adFree,
    'priorityAi': priorityAi,
  };

  int get maxPdfBytes => maxPdfMb * 1024 * 1024;
  int get maxImageBytes => maxImageMb * 1024 * 1024;
}

/// How a paid plan is billed.
enum BillingPeriod {
  monthly,
  yearly;

  String get label => this == monthly ? 'Monthly' : 'Yearly';

  /// "month" / "year", for "$3 / month".
  String get unit => this == monthly ? 'month' : 'year';

  static BillingPeriod parse(Object? v) =>
      v == 'yearly' ? BillingPeriod.yearly : BillingPeriod.monthly;
}

class PlanInfo {
  final PlanId id;
  final int priceUsdMonthly;
  final int priceUsdYearly;

  /// App Store product ids; null for Free.
  final String? productId;
  final String? productIdYearly;
  final PlanLimits limits;

  const PlanInfo(
    this.id,
    this.priceUsdMonthly,
    this.productId,
    this.limits, {
    this.priceUsdYearly = 0,
    this.productIdYearly,
  });

  String get name => id.label;
  String get priceLabel => priceLabelFor(BillingPeriod.monthly);

  int priceUsd(BillingPeriod period) =>
      period == BillingPeriod.yearly ? priceUsdYearly : priceUsdMonthly;

  String? productFor(BillingPeriod period) =>
      period == BillingPeriod.yearly ? productIdYearly : productId;

  /// List price text for [period], e.g. "$30".
  String priceLabelFor(BillingPeriod period) {
    final v = priceUsd(period);
    return v == 0 ? 'Free' : '\$$v';
  }

  /// What a year saves compared with twelve months, as a whole percent.
  int get yearlySavingsPercent {
    final full = priceUsdMonthly * 12;
    if (full == 0 || priceUsdYearly == 0) return 0;
    return ((full - priceUsdYearly) * 100 / full).round();
  }

  /// The yearly price spread over twelve months, e.g. "$2.50".
  String get yearlyPerMonthLabel =>
      '\$${(priceUsdYearly / 12).toStringAsFixed(2)}';
}

const kTrialDays = 7;

/// The plan whose limits a trial grants.
const kTrialPlan = PlanId.pro;

const _kDefaultPlans = <PlanId, PlanInfo>{
  PlanId.free: PlanInfo(
    PlanId.free,
    0,
    null,
    PlanLimits(
      aiQuizzesPerMonth: 3,
      aiRequestsPerDay: 30,
      maxQuestionsPerQuiz: 10,
      maxFilesPerQuiz: 1,
      maxPdfMb: 5,
      maxImageMb: 3,
      maxContextChars: 8000,
      hardDifficulty: false,
      canRegenerate: false,
      maxSavedQuizzes: 5,
      maxLibraryDocs: 10,
      adFree: false,
      priorityAi: false,
    ),
  ),
  PlanId.pro: PlanInfo(
    PlanId.pro,
    3,
    'com.studybuddy.studybuddy.pro.monthly',
    priceUsdYearly: 30,
    productIdYearly: 'com.studybuddy.studybuddy.pro.yearly',
    PlanLimits(
      aiQuizzesPerMonth: 60,
      aiRequestsPerDay: 300,
      maxQuestionsPerQuiz: 20,
      maxFilesPerQuiz: 5,
      maxPdfMb: 20,
      maxImageMb: 10,
      maxContextChars: 28000,
      hardDifficulty: true,
      canRegenerate: true,
      maxSavedQuizzes: 100,
      maxLibraryDocs: 100,
      adFree: true,
      priorityAi: false,
    ),
  ),
  PlanId.max: PlanInfo(
    PlanId.max,
    5,
    'com.studybuddy.studybuddy.max.monthly',
    priceUsdYearly: 50,
    productIdYearly: 'com.studybuddy.studybuddy.max.yearly',
    PlanLimits(
      aiQuizzesPerMonth: 600,
      aiRequestsPerDay: 1500,
      maxQuestionsPerQuiz: 30,
      maxFilesPerQuiz: 10,
      maxPdfMb: 50,
      maxImageMb: 25,
      maxContextChars: 60000,
      hardDifficulty: true,
      canRegenerate: true,
      maxSavedQuizzes: 1000,
      maxLibraryDocs: 300,
      adFree: true,
      priorityAi: true,
    ),
  ),
};

/// The plans in effect: the built-in defaults, overlaid by what the server reports.
final Map<PlanId, PlanInfo> kPlans = Map.of(_kDefaultPlans);

/// Adopts the numbers in the server's `catalog` (prices, limits, product ids)
/// for the plans this build knows. Unknown plans and malformed values are ignored.
void applyServerCatalog(Object? catalog) {
  final plans = catalog is Map ? catalog['plans'] : null;
  if (plans is! Map) return;
  for (final id in PlanId.values) {
    final j = plans[id.name];
    if (j is! Map) continue;
    final old = kPlans[id]!;
    int n(String k, int d) => j[k] is num ? (j[k] as num).toInt() : d;
    String? s(String k, String? d) {
      if (!j.containsKey(k)) return d;
      final v = j[k];
      return v == null ? null : (v is String ? v : d);
    }
    kPlans[id] = id == PlanId.free
        ? PlanInfo(
            id,
            0,
            null,
            PlanLimits.fromJson(j['limits'], old.limits),
          )
        : PlanInfo(
            id,
            n('priceUsdMonthly', old.priceUsdMonthly),
            s('productId', old.productId),
            PlanLimits.fromJson(j['limits'], old.limits),
            priceUsdYearly: n('priceUsdYearly', old.priceUsdYearly),
            productIdYearly: s('productIdYearly', old.productIdYearly),
          );
  }
}

/// Back to the built-in plans (tests, sign-out).
void resetPlanCatalog() => kPlans
  ..clear()
  ..addAll(_kDefaultPlans);

PlanLimits limitsFor(PlanId plan) => kPlans[plan]!.limits;

/// Maps an App Store product id back to its plan.
PlanId? planForProduct(String? productId) {
  if (productId == null) return null;
  for (final p in kPlans.values) {
    if (p.productId == productId || p.productIdYearly == productId) {
      return p.id;
    }
  }
  return null;
}

/// Whether [productId] is a monthly or a yearly product (monthly when unknown).
BillingPeriod billingForProduct(String? productId) {
  for (final p in kPlans.values) {
    if (p.productIdYearly != null && p.productIdYearly == productId) {
      return BillingPeriod.yearly;
    }
  }
  return BillingPeriod.monthly;
}

/// Product ids to ask the App Store about.
Set<String> get kProductIds => {
  for (final p in kPlans.values) ...[
    if (p.productId != null) p.productId!,
    if (p.productIdYearly != null) p.productIdYearly!,
  ],
};
