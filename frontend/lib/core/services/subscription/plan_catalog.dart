import 'package:flutter/foundation.dart' show immutable;

/// The plans StudyBuddy sells and what each one allows.
///
/// The server owns the catalogue. `backend/src/plans.json` holds its built-in
/// defaults and this file keeps a copy (a test keeps the two identical) that is
/// only used offline and on first launch. Every subscription response carries
/// the live `catalog`; [applyServerCatalog] replaces the plans with it, so an
/// admin can add, rename, edit, disable or delete a plan with no app update.

/// A plan id such as `free`, `pro` or any custom id the admin created.
///
/// Not an enum: the set of plans is decided by the server. Equality is by id.
@immutable
class PlanId {
  final String name;
  const PlanId._(this.name);

  static const free = PlanId._('free');
  static const pro = PlanId._('pro');
  static const max = PlanId._('max');

  /// Any string is a valid id (unknown plans must never crash the app);
  /// null or blank means Free.
  static PlanId parse(Object? v) {
    if (v is! String) return free;
    final id = v.trim();
    return id.isEmpty ? free : PlanId._(id);
  }

  /// The plans on offer right now (active), lowest rank first.
  static List<PlanId> get values => [
    for (final p in kPlans.values)
      if (p.active) p.id,
  ];

  /// Every plan the catalogue knows, including disabled ones.
  static List<PlanId> get all => List.unmodifiable(kPlans.keys);

  /// Display name from the catalogue, else the id in Title case.
  String get label {
    final n = kPlans[this]?.name;
    return n == null || n.isEmpty ? _titleCase(name) : n;
  }

  /// Position in the catalogue (higher = more generous). Unknown plans rank
  /// lowest so every known plan counts as an upgrade from them.
  int get rank => kPlans[this]?.rank ?? 0;

  bool get isPaid => name != 'free';

  @override
  bool operator ==(Object other) => other is PlanId && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'PlanId($name)';
}

String _titleCase(String id) {
  final t = id.trim();
  return t.isEmpty ? 'Free' : t[0].toUpperCase() + t.substring(1);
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

  /// Short marketing text under the plan name; may be empty.
  final String description;

  /// Marketing bullets from the admin. Empty = the app generates them from [limits].
  final List<String> features;

  /// Order in the catalogue, lowest first. Higher = more generous.
  final int rank;

  /// False once an admin disables the plan: it is not sold or listed, but people
  /// who already hold it keep its [name] and [limits].
  final bool active;

  final String _name;

  const PlanInfo(
    this.id,
    this.priceUsdMonthly,
    this.productId,
    this.limits, {
    this.priceUsdYearly = 0,
    this.productIdYearly,
    String name = '',
    this.description = '',
    this.features = const [],
    this.rank = 0,
    this.active = true,
  }) : _name = name; // ignore: prefer_initializing_formals

  /// Display name from the server; the Title-cased id when it sent none.
  String get name => _name.isNotEmpty ? _name : _titleCase(id.name);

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

const kDefaultTrialDays = 3;

/// Length of the free trial. Updated from the server's catalog.
int kTrialDays = kDefaultTrialDays;

/// The plan whose limits a trial grants. Updated from the server's catalog.
PlanId kTrialPlan = PlanId.pro;

const _kDefaultPlans = <PlanInfo>[
  PlanInfo(
    PlanId.free,
    0,
    null,
    name: 'Free',
    rank: 1,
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
  PlanInfo(
    PlanId.pro,
    3,
    'com.studybuddy.studybuddy.pro.monthly',
    name: 'Starter',
    rank: 2,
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
  PlanInfo(
    PlanId.max,
    5,
    'com.studybuddy.studybuddy.max.monthly',
    name: 'Pro',
    rank: 3,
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
];

Map<PlanId, PlanInfo> _defaultMap() => {
  for (final p in _kDefaultPlans) p.id: p,
};

/// The plans in effect, in rank order (lowest first): the built-in defaults
/// until the server's catalog arrives, then exactly what the server lists.
final Map<PlanId, PlanInfo> kPlans = _defaultMap();

/// Adopts the server's `catalog`: the plans, trial length and trial plan.
///
/// The catalog REPLACES the plans (plans it does not list disappear), but only
/// when it has a usable `free` entry; anything else is ignored as malformed.
/// Fields a plan leaves out keep the built-in value of the same id (or Free's
/// limits for a plan this build has never heard of).
void applyServerCatalog(Object? catalog) {
  if (catalog is! Map) return;
  final plans = catalog['plans'];
  if (plans is! Map || plans['free'] is! Map) return;

  final defaults = _defaultMap();
  final entries = <(int, PlanInfo)>[];

  PlanInfo? parse(String idName, Object? raw, PlanLimits freeLimits, int pos) {
    if (raw is! Map || idName.trim().isEmpty) return null;
    final id = PlanId.parse(idName);
    final old = defaults[id];
    int n(String k, int d) => raw[k] is num ? (raw[k] as num).toInt() : d;
    String? s(String k, String? d) {
      if (!raw.containsKey(k)) return d;
      final v = raw[k];
      return v == null ? null : (v is String ? v : d);
    }

    final features = raw['features'];
    final isFree = id == PlanId.free;
    return PlanInfo(
      id,
      isFree ? 0 : n('priceUsdMonthly', old?.priceUsdMonthly ?? 0),
      isFree ? null : s('productId', old?.productId),
      PlanLimits.fromJson(raw['limits'], old?.limits ?? freeLimits),
      priceUsdYearly: isFree ? 0 : n('priceUsdYearly', old?.priceUsdYearly ?? 0),
      productIdYearly: isFree ? null : s('productIdYearly', old?.productIdYearly),
      name: (s('name', old?.name) ?? '').trim(),
      description: (s('description', old?.description) ?? '').trim(),
      features: features is List
          ? [
              for (final f in features)
                if (f is String && f.trim().isNotEmpty) f.trim(),
            ].take(10).toList(growable: false)
          : const [],
      rank: n('rank', pos + 1),
      // Free can never be switched off: every account needs somewhere to land.
      active: isFree || raw['active'] != false,
    );
  }

  final free = parse('free', plans['free'], kPlans[PlanId.free]!.limits, 0);
  if (free == null) return;
  var pos = 0;
  for (final e in plans.entries) {
    final key = e.key;
    if (key is! String) continue;
    final info = key == 'free' ? free : parse(key, e.value, free.limits, pos);
    if (info != null) entries.add((pos, info));
    pos++;
  }
  // Rank order; the server's own order breaks ties.
  entries.sort((a, b) {
    final r = a.$2.rank.compareTo(b.$2.rank);
    return r != 0 ? r : a.$1.compareTo(b.$1);
  });
  kPlans
    ..clear()
    ..addEntries([for (final e in entries) MapEntry(e.$2.id, e.$2)]);

  final days = catalog['trialDays'];
  if (days is num && days >= 0) kTrialDays = days.toInt();
  final tp = catalog['trialPlan'];
  if (tp is String && tp.trim().isNotEmpty) kTrialPlan = PlanId.parse(tp);
}

/// Back to the built-in plans and trial (tests, sign-out).
void resetPlanCatalog() {
  kPlans
    ..clear()
    ..addAll(_defaultMap());
  kTrialDays = kDefaultTrialDays;
  kTrialPlan = PlanId.pro;
}

/// Limits of [plan]; a plan the catalogue no longer lists gets Free's.
PlanLimits limitsFor(PlanId plan) =>
    (kPlans[plan] ?? kPlans[PlanId.free] ?? _defaultMap()[PlanId.free]!).limits;

/// The cheapest step up from [plan]: the next active paid plan with a higher
/// rank, or null when [plan] is already the best one on offer.
PlanId? nextPlanAbove(PlanId plan) {
  final r = plan.rank;
  PlanInfo? best;
  for (final p in kPlans.values) {
    if (!p.active || !p.id.isPaid || p.rank <= r) continue;
    if (best == null || p.rank < best.rank) best = p;
  }
  return best?.id;
}

/// No active paid plan sits above [plan] (including when it is disabled and
/// outranks everything on offer): there is nothing to upgrade to.
bool isTopPlan(PlanId plan) => nextPlanAbove(plan) == null;

/// The paid plans on offer, lowest rank first.
List<PlanInfo> activePaidPlans() => [
  for (final p in kPlans.values)
    if (p.active && p.id.isPaid) p,
];

/// The paid plans on offer whose limits pass [test], lowest rank first.
List<PlanInfo> paidPlansWhere(bool Function(PlanLimits) test) => [
  for (final p in activePaidPlans())
    if (test(p.limits)) p,
];

/// Names of [plans] as the admin set them, joined for a sentence:
/// "Starter", "Starter and Pro", "Starter, Pro and Max". [fallback] when empty.
String planNames(List<PlanInfo> plans, {String fallback = 'a paid plan'}) {
  final names = [for (final p in plans) p.id.label];
  if (names.isEmpty) return fallback;
  if (names.length == 1) return names.first;
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// Difficulty chip text when the current plan can't use Hard: "Hard · Starter"
/// (the cheapest plan that can), or just "Hard" when no plan on offer can.
String hardLockedLabel() {
  final plans = paidPlansWhere((l) => l.hardDifficulty);
  return plans.isEmpty ? 'Hard' : 'Hard · ${plans.first.id.label}';
}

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
  for (final p in kPlans.values)
    if (p.active) ...[
    if (p.productId != null) p.productId!,
    if (p.productIdYearly != null) p.productIdYearly!,
  ],
};
