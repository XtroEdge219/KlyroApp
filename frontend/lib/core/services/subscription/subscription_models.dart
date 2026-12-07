import 'plan_catalog.dart';

/// Where the user's access currently comes from.
enum SubscriptionStatus {
  /// No paid access (never subscribed, or the trial/subscription ended).
  free,

  /// Inside the 7-day trial of premium features.
  trial,

  /// Paid and renewing.
  active,

  /// Paid for the current period, but auto-renew is off, so it ends then.
  cancelled,

  /// A renewal payment failed; Apple is retrying and access continues for now.
  grace,

  /// Payment kept failing and the period has ended — no paid access.
  billingRetry,

  /// The subscription ran out.
  expired,

  /// Apple refunded or revoked the purchase.
  revoked;

  static SubscriptionStatus parse(Object? v) => switch (v) {
    'trial' => trial,
    'active' => active,
    'cancelled' => cancelled,
    'grace' => grace,
    'billing_retry' => billingRetry,
    'expired' => expired,
    'revoked' => revoked,
    _ => free,
  };

  /// True when this status is currently granting paid features.
  bool get grantsAccess =>
      this == trial || this == active || this == cancelled || this == grace;
}

class UsageInfo {
  final int used;
  final int limit;
  final DateTime? resetsAt;

  const UsageInfo({this.used = 0, this.limit = 0, this.resetsAt});

  int get remaining => (limit - used).clamp(0, limit);
  bool get exhausted => limit > 0 && used >= limit;
}

DateTime? _date(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toUtc() : null;

Map<String, Object?> _map(Object? v) =>
    v is Map ? v.cast<String, Object?>() : const <String, Object?>{};

const _kManageUrl = 'https://apps.apple.com/account/subscriptions';

/// Everything the app knows about the signed-in user's plan. Mirrors the JSON
/// the server returns from `GET /api/subscription`.
class SubscriptionInfo {
  final PlanId plan;
  final SubscriptionStatus status;
  final PlanLimits limits;
  final UsageInfo usage;

  /// The paid plan on record (even if it has lapsed), if any.
  final PlanId? subscribedPlan;
  final bool autoRenew;

  /// How the paid plan on record is billed (null when there is none).
  final BillingPeriod? billing;

  /// A downgrade that starts at the next renewal.
  final PlanId? pendingPlan;
  final DateTime? expiresAt;
  final bool lapsed;
  final String? environment;

  /// Who bills the paid plan on record: `apple` (App Store) or `stripe` (card).
  final String? provider;

  /// The server can take card payments (Stripe is configured).
  final bool stripeEnabled;

  final bool trialEligible;
  final DateTime? trialStartedAt;
  final DateTime? trialEndsAt;
  final int trialDays;

  /// Ties App Store purchases to this account (StoreKit `appAccountToken`).
  final String? appAccountToken;
  final String manageUrl;

  /// Server clock minus device clock when this was received, so a wrong device
  /// clock cannot stretch a trial in the UI.
  final Duration clockOffset;

  const SubscriptionInfo({
    required this.plan,
    required this.status,
    required this.limits,
    this.usage = const UsageInfo(),
    this.subscribedPlan,
    this.autoRenew = false,
    this.billing,
    this.pendingPlan,
    this.expiresAt,
    this.lapsed = false,
    this.environment,
    this.provider,
    this.stripeEnabled = false,
    this.trialEligible = false,
    this.trialStartedAt,
    this.trialEndsAt,
    this.trialDays = kDefaultTrialDays,
    this.appAccountToken,
    this.manageUrl = _kManageUrl,
    this.clockOffset = Duration.zero,
  });

  /// Before anything is known: Free, no trial offered.
  factory SubscriptionInfo.initial() => SubscriptionInfo(
    plan: PlanId.free,
    status: SubscriptionStatus.free,
    limits: limitsFor(PlanId.free),
    usage: UsageInfo(limit: limitsFor(PlanId.free).aiQuizzesPerMonth),
    trialDays: kTrialDays,
  );

  factory SubscriptionInfo.fromJson(
    Map<String, Object?> j, {
    DateTime? received,
  }) {
    // The server's current prices and limits come along with every response.
    applyServerCatalog(j['catalog']);
    final plan = PlanId.parse(j['plan']);
    final sub = _map(j['subscription']);
    final trial = _map(j['trial']);
    final usage = _map(j['usage']);
    final limits = PlanLimits.fromJson(j['limits'], limitsFor(plan));
    final serverTime = _date(j['serverTime']);
    return SubscriptionInfo(
      plan: plan,
      status: SubscriptionStatus.parse(j['status']),
      limits: limits,
      usage: UsageInfo(
        used: (usage['used'] as num?)?.toInt() ?? 0,
        limit: (usage['limit'] as num?)?.toInt() ?? limits.aiQuizzesPerMonth,
        resetsAt: _date(usage['resetsAt']),
      ),
      subscribedPlan: sub['plan'] == null ? null : PlanId.parse(sub['plan']),
      autoRenew: sub['autoRenew'] == true,
      billing: sub['plan'] == null
          ? null
          : sub['billing'] != null
          ? BillingPeriod.parse(sub['billing'])
          : billingForProduct(sub['productId'] as String?),
      pendingPlan: sub['pendingPlan'] == null
          ? null
          : PlanId.parse(sub['pendingPlan']),
      expiresAt: _date(sub['expiresAt']),
      lapsed: sub['lapsed'] == true,
      environment: sub['environment'] as String?,
      provider: sub['provider'] as String?,
      stripeEnabled: _map(j['payments'])['stripe'] == true,
      trialEligible: trial['eligible'] == true,
      trialStartedAt: _date(trial['startedAt']),
      trialEndsAt: _date(trial['endsAt']),
      trialDays: (trial['days'] as num?)?.toInt() ?? kTrialDays,
      appAccountToken: j['appAccountToken'] as String?,
      manageUrl: (j['manageUrl'] as String?) ?? _kManageUrl,
      clockOffset: serverTime == null
          ? Duration.zero
          : serverTime.difference((received ?? DateTime.now()).toUtc()),
    );
  }

  SubscriptionInfo copyWith({UsageInfo? usage, bool? trialEligible}) =>
      SubscriptionInfo(
        plan: plan,
        status: status,
        limits: limits,
        usage: usage ?? this.usage,
        subscribedPlan: subscribedPlan,
        autoRenew: autoRenew,
        billing: billing,
        pendingPlan: pendingPlan,
        expiresAt: expiresAt,
        lapsed: lapsed,
        environment: environment,
        provider: provider,
        stripeEnabled: stripeEnabled,
        trialEligible: trialEligible ?? this.trialEligible,
        trialStartedAt: trialStartedAt,
        trialEndsAt: trialEndsAt,
        trialDays: trialDays,
        appAccountToken: appAccountToken,
        manageUrl: manageUrl,
        clockOffset: clockOffset,
      );

  /// The state at [now] (device time). Access ends the moment the trial or the
  /// paid period runs out, even if the app has not been able to reach the server.
  SubscriptionInfo resolve(DateTime now) {
    final end = nextBoundary;
    if (end == null || end.isAfter(now.toUtc().add(clockOffset))) return this;
    final wasTrial = status == SubscriptionStatus.trial;
    final free = limitsFor(PlanId.free);
    return SubscriptionInfo(
      plan: PlanId.free,
      status: wasTrial ? SubscriptionStatus.free : SubscriptionStatus.expired,
      limits: free,
      usage: UsageInfo(
        used: usage.used,
        limit: free.aiQuizzesPerMonth,
        resetsAt: usage.resetsAt,
      ),
      subscribedPlan: subscribedPlan,
      billing: billing,
      expiresAt: expiresAt,
      lapsed: !wasTrial,
      environment: environment,
      provider: provider,
      stripeEnabled: stripeEnabled,
      trialStartedAt: trialStartedAt,
      trialEndsAt: trialEndsAt,
      trialDays: trialDays,
      appAccountToken: appAccountToken,
      manageUrl: manageUrl,
      clockOffset: clockOffset,
    );
  }

  bool get onTrial => status == SubscriptionStatus.trial;

  /// The paid plan on record is billed by card (not the App Store).
  bool get paidByCard => provider == 'stripe';

  /// Paying (or in the grace period of paying) — not just trialling.
  bool get isSubscriber =>
      status == SubscriptionStatus.active ||
      status == SubscriptionStatus.cancelled ||
      status == SubscriptionStatus.grace;

  /// The trial was used and has ended.
  bool get trialUsedUp => trialEndsAt != null && !onTrial;

  int trialDaysLeft(DateTime now) {
    final end = trialEndsAt;
    if (!onTrial || end == null) return 0;
    final left = end.difference(now.toUtc().add(clockOffset));
    return left.isNegative ? 0 : (left.inMinutes / (24 * 60)).ceil();
  }

  /// The earliest moment this state would change by itself.
  DateTime? get nextBoundary => switch (status) {
    SubscriptionStatus.trial => trialEndsAt,
    SubscriptionStatus.active ||
    SubscriptionStatus.cancelled ||
    SubscriptionStatus.grace => expiresAt,
    _ => null,
  };

  /// Short label for the user's current plan ("Starter", "Starter trial", "Free").
  String get planLabel => onTrial ? '${plan.label} trial' : plan.label;
}
