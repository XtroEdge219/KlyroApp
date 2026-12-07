import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/subscription/plan_catalog.dart';
import '../../core/services/subscription/subscription_controller.dart';
import '../../core/services/subscription/subscription_models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/app_loader.dart';
import '../../core/widgets/ios_widgets.dart';
import 'legal.dart';

// ───────────────────────────── Entry points ─────────────────────────────

/// Opens the plans screen above everything else. [reason] explains why it
/// opened ("Hard questions are part of Starter") and closes it again after a
/// successful purchase so the user can carry on with what they were doing.
Future<void> showPaywall(BuildContext context, {String? reason}) =>
    pushFullScreen<void>(
      context,
      PaywallScreen(reason: reason),
      fullscreenDialog: true,
    );

/// "This needs a higher plan" alert with a way to see the plans.
Future<void> showUpgradePrompt(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final see = await showAppConfirm(
    context,
    title: title,
    message: message,
    confirmLabel: 'See plans',
    cancelLabel: 'Not now',
  );
  if (see && context.mounted) {
    await showPaywall(context, reason: message);
  }
}

// ───────────────────────────── Wording ─────────────────────────────

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _date(DateTime? t) {
  if (t == null) return '';
  final d = t.toLocal();
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

String _num(int n) {
  final s = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}

/// One line describing where the account stands ("Renews 4 Jan 2027").
String subscriptionSummary(SubscriptionInfo i, DateTime now) {
  return switch (i.status) {
    SubscriptionStatus.trial =>
      '${i.trialDaysLeft(now)} ${i.trialDaysLeft(now) == 1 ? 'day' : 'days'} left · ends ${_date(i.trialEndsAt)}',
    SubscriptionStatus.active =>
      i.pendingPlan != null
          ? 'Switches to ${i.pendingPlan!.label} on ${_date(i.expiresAt)}'
          : i.expiresAt == null
          ? (i.billing == BillingPeriod.yearly
                ? 'Renews yearly'
                : 'Renews monthly')
          : 'Renews ${_date(i.expiresAt)}',
    SubscriptionStatus.cancelled =>
      'Won’t renew · access until ${_date(i.expiresAt)}',
    SubscriptionStatus.grace =>
      'Payment issue · access until ${_date(i.expiresAt)}',
    SubscriptionStatus.billingRetry => 'Payment failed · paid features paused',
    SubscriptionStatus.expired => 'Ended ${_date(i.expiresAt)}',
    SubscriptionStatus.revoked => 'Refunded · paid access ended',
    SubscriptionStatus.free =>
      i.trialUsedUp
          ? 'Trial ended ${_date(i.trialEndsAt)}'
          : i.trialEligible
          ? '${i.trialDays}-day ${kTrialPlan.label} trial available'
          : 'Basic features',
  };
}

(String, AppTone) _statusPill(SubscriptionInfo i) => switch (i.status) {
  SubscriptionStatus.trial => ('Trial', AppTone.info),
  SubscriptionStatus.active => ('Active', AppTone.success),
  SubscriptionStatus.cancelled => ('Ending', AppTone.warning),
  SubscriptionStatus.grace => ('Payment issue', AppTone.warning),
  SubscriptionStatus.billingRetry => ('Payment failed', AppTone.danger),
  SubscriptionStatus.expired => ('Ended', AppTone.neutral),
  SubscriptionStatus.revoked => ('Refunded', AppTone.danger),
  SubscriptionStatus.free => ('Free', AppTone.neutral),
};

/// The bullets on a plan's card: the admin's own `features` when there are any,
/// otherwise a list generated from the plan's limits.
List<String> planBullets(PlanInfo plan) {
  if (plan.features.isNotEmpty) return plan.features;
  final l = plan.limits;
  final pdf = 'PDFs up to ${l.maxPdfMb} MB';
  return [
    '${_num(l.aiQuizzesPerMonth)} AI quizzes a month',
    'Up to ${l.maxQuestionsPerQuiz} questions per quiz',
    l.maxFilesPerQuiz == 1
        ? '1 file per quiz, $pdf'
        : '${l.maxFilesPerQuiz} files per quiz, $pdf',
    if (l.hardDifficulty) 'Hard difficulty',
    if (l.canRegenerate) 'New questions from the same material',
    if (l.adFree) 'No ads',
    if (l.priorityAi) 'Priority AI: files are read in parallel',
    // The Free card is where the trial is advertised.
    if (!plan.id.isPaid &&
        kTrialDays > 0 &&
        kTrialPlan.isPaid &&
        (kPlans[kTrialPlan]?.active ?? false))
      '$kTrialDays-day free trial of ${kTrialPlan.label}',
  ];
}

// ───────────────────────────── Usage meter ─────────────────────────────

/// "2 of 3 AI quizzes used this month" with a bar. Reads the live plan.
class UsageMeter extends StatelessWidget {
  const UsageMeter({super.key});

  @override
  Widget build(BuildContext context) {
    final sub = AppScope.of(context).subscription;
    final usage = sub.usage;
    final limit = usage.limit;
    if (limit <= 0) return const SizedBox.shrink();
    final used = usage.used.clamp(0, limit);
    final reset = usage.resetsAt;
    return Semantics(
      label: '$used of $limit AI quizzes used this month',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'AI quizzes this month',
                  style: AppTypography.footnote,
                ),
              ),
              Text(
                '$used of $limit',
                style: AppTypography.footnote.copyWith(
                  fontWeight: FontWeight.w600,
                  color: usage.exhausted
                      ? AppColors.errorText
                      : AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          AppProgressBar(
            value: limit == 0 ? 0 : used / limit,
            color: usage.exhausted ? AppColors.error : AppColors.primary,
          ),
          if (reset != null) ...[
            const SizedBox(height: 6),
            Text('Resets ${_date(reset)}', style: AppTypography.caption),
          ],
        ],
      ),
    );
  }
}

// ───────────────────────────── Settings entry ─────────────────────────────

/// The "Subscription" row for the settings screens.
class SubscriptionSettingsRow extends StatelessWidget {
  const SubscriptionSettingsRow({super.key});

  @override
  Widget build(BuildContext context) {
    final sub = AppScope.of(context).subscription;
    final info = sub.info;
    return AppRow(
      icon: CupertinoIcons.star_circle_fill,
      title: 'Subscription',
      subtitle: subscriptionSummary(info, sub.now),
      value: info.planLabel,
      chevron: true,
      onTap: () => showPaywall(context),
    );
  }
}

// ───────────────────────────── Paywall ─────────────────────────────

class PaywallScreen extends StatefulWidget {
  final String? reason;
  const PaywallScreen({super.key, this.reason});

  @override
  State<PaywallScreen> createState() => _PaywallScreenState();
}

enum _Busy { none, trial, restore }

class _PaywallScreenState extends State<PaywallScreen> {
  _Busy _busy = _Busy.none;
  BillingPeriod? _period;

  SubscriptionController get _sub => AppScope.read(context).subscription;

  /// What the toggle shows: the user's pick, else how they pay now, else monthly.
  BillingPeriod get _chosen {
    final want = _period ?? _sub.info.billing ?? BillingPeriod.monthly;
    // Yearly only exists while some plan on offer has a yearly price.
    return want == BillingPeriod.yearly && !_anyYearly
        ? BillingPeriod.monthly
        : want;
  }

  bool get _anyYearly => activePaidPlans().any((p) => p.priceUsdYearly > 0);

  @override
  void initState() {
    super.initState();
    // Always show the latest plans: the admin may have changed them since the
    // last response. The page redraws when the controller has them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_sub.refresh());
    });
  }

  void _report(ActionResult r, {String failTitle = 'Something went wrong'}) {
    if (!mounted) return;
    if (r.ok) {
      AppToast.show(context, r.message ?? 'Done');
    } else if (r.pending) {
      showAppAlert(
        context,
        title: _sub.canPayByCard ? 'Complete your payment' : 'Waiting for approval',
        message: r.message,
      );
    } else if (!r.canceled) {
      showAppAlert(context, title: failTitle, message: r.message);
    }
  }

  Future<void> _buy(PlanId plan, BillingPeriod period) async {
    final r = await _sub.purchase(plan, period: period);
    _report(r, failTitle: 'Purchase not completed');
    if (r.ok && mounted && widget.reason != null) Navigator.of(context).pop();
  }

  Future<void> _startTrial() async {
    setState(() => _busy = _Busy.trial);
    final r = await _sub.startTrial();
    if (!mounted) return;
    setState(() => _busy = _Busy.none);
    _report(r, failTitle: 'Couldn’t start the trial');
    if (r.ok && widget.reason != null) Navigator.of(context).pop();
  }

  Future<void> _restore() async {
    setState(() => _busy = _Busy.restore);
    final r = await _sub.restore();
    if (!mounted) return;
    setState(() => _busy = _Busy.none);
    _report(r, failTitle: 'Nothing to restore');
  }

  Future<void> _openApple() async {
    final card = _sub.info.paidByCard;
    final ok = await _sub.manage();
    if (!ok && mounted) {
      await showAppAlert(
        context,
        title: card ? 'Couldn’t open billing' : 'Open your App Store settings',
        message: card
            ? 'The billing page didn’t open. Check your connection and try again.'
            : 'On your iPhone, open Settings, tap your name, then Subscriptions '
                  'and choose StudyBuddy.',
      );
    }
  }

  Future<void> _resume() async {
    final r = await _sub.setCardRenewal(true);
    _report(r);
  }

  Future<void> _cancel() async {
    final info = _sub.info;
    if (info.onTrial) {
      final ok = await showAppConfirm(
        context,
        title: 'End your free trial?',
        message:
            'You’ll go back to the Free plan right away. You can’t start '
            'another trial.',
        confirmLabel: 'End trial',
        cancelLabel: 'Keep trial',
        destructive: true,
      );
      if (!ok || !mounted) return;
      TrialEndedPromptHost.suppress = true;
      final r = await _sub.cancelTrial();
      await TrialEndedPromptHost.markHandled(_sub.info);
      TrialEndedPromptHost.suppress = false;
      _report(r);
      return;
    }
    if (info.paidByCard) {
      final ok = await showAppConfirm(
        context,
        title: 'Cancel ${info.plan.label}?',
        message:
            'You won’t be charged again. You keep ${info.plan.label} until '
            '${_date(info.expiresAt)}, and you can resume any time before then.',
        confirmLabel: 'Cancel plan',
        cancelLabel: 'Keep plan',
        destructive: true,
      );
      if (!ok || !mounted) return;
      _report(await _sub.setCardRenewal(false));
      return;
    }
    final ok = await showAppConfirm(
      context,
      title: 'Cancel ${info.plan.label}?',
      message:
          'Apple handles cancellations, so this opens your App Store '
          'subscription settings. You keep ${info.plan.label} until '
          '${_date(info.expiresAt)}.',
      confirmLabel: 'Open settings',
      cancelLabel: 'Keep plan',
      destructive: true,
    );
    if (ok && mounted) await _openApple();
  }

  void _showTerms({required bool privacy}) =>
      _showSubscriptionTerms(context, privacy: privacy);

  @override
  Widget build(BuildContext context) {
    final sub = AppScope.of(context).subscription;
    final info = sub.info;
    final now = sub.now;
    final lockedOut = sub.busy || _busy != _Busy.none;

    return AppPage(
      title: 'Plans',
      showBackButton: false,
      leading: AppNavTextButton(
        label: 'Close',
        onPressed: () => Navigator.of(context).pop(),
      ),
      onRefresh: () async {
        await sub.refresh();
      },
      children: [
        if (widget.reason != null) ...[
          _Notice(
            icon: CupertinoIcons.lock_fill,
            text: widget.reason!,
            tone: AppTone.info,
          ),
          const SizedBox(height: AppSpacing.standard),
        ],
        _StatusCard(info: info, now: now),
        const SizedBox(height: AppSpacing.standard),
        ..._notices(sub, info),
        if (sub.canStartTrial) ...[
          _TrialCard(
            days: info.trialDays,
            loading: _busy == _Busy.trial,
            onStart: lockedOut ? null : _startTrial,
          ),
          const SizedBox(height: AppSpacing.standard),
        ],
        if (_anyYearly) ...[
          _BillingToggle(
            value: _chosen,
            savePercent: activePaidPlans().fold(
              0,
              (best, p) => p.yearlySavingsPercent > best
                  ? p.yearlySavingsPercent
                  : best,
            ),
            onChanged: (v) => setState(() => _period = v),
          ),
          const SizedBox(height: AppSpacing.standard),
        ],
        // Free has no yearly price, so it only shows under monthly billing.
        // A paid plan without a yearly price stays on its monthly price.
        for (final plan in kPlans.values)
          if (plan.active && (_chosen == BillingPeriod.monthly || plan.id.isPaid)) ...[
            Builder(
              builder: (_) {
                final period =
                    _chosen == BillingPeriod.yearly && plan.priceUsdYearly > 0
                    ? BillingPeriod.yearly
                    : BillingPeriod.monthly;
                return _PlanCard(
                  plan: plan,
                  period: period,
                  price: plan.id.isPaid ? sub.priceFor(plan.id, period) : 'Free',
                  info: info,
                  canPurchase: sub.canPurchase,
                  canStartTrial: sub.canStartTrial,
                  buying: sub.buying == plan.id,
                  disabled: lockedOut,
                  onBuy: () => _buy(plan.id, period),
                );
              },
            ),
            const SizedBox(height: AppSpacing.standard),
          ],
        const SizedBox(height: AppSpacing.xs),
        _Comparison(current: info.plan),
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'Manage',
          footer: sub.canPurchase
              ? null
              : 'Subscriptions are bought in the StudyBuddy iPhone app. Your '
                    'plan shows up here on every device you sign in on.',
          children: [
            if (!sub.canPayByCard)
              AppRow(
              icon: CupertinoIcons.arrow_2_circlepath,
              title: 'Restore purchases',
              subtitle: 'Already subscribed with this Apple ID?',
              chevron: _busy != _Busy.restore,
              trailing: _busy == _Busy.restore
                  ? const AppSpinner(size: 20)
                  : null,
              onTap: lockedOut ? null : _restore,
            ),
            if (info.isSubscriber)
              AppRow(
                icon: CupertinoIcons.creditcard_fill,
                title: 'Manage subscription',
                subtitle: info.paidByCard
                    ? 'Update your card and see invoices'
                    : 'Change plan or payment method in the App Store',
                chevron: true,
                onTap: lockedOut ? null : _openApple,
              ),
            if (info.isSubscriber && info.paidByCard && !info.autoRenew)
              AppRow(
                icon: CupertinoIcons.arrow_clockwise_circle_fill,
                title: 'Resume subscription',
                subtitle: 'Keep ${info.plan.label} after ${_date(info.expiresAt)}',
                chevron: true,
                onTap: lockedOut ? null : _resume,
              ),
            if (info.isSubscriber && info.autoRenew)
              AppRow(
                icon: CupertinoIcons.xmark_circle_fill,
                iconColor: AppColors.error,
                title: 'Cancel subscription',
                destructive: true,
                onTap: lockedOut ? null : _cancel,
              ),
            if (info.onTrial)
              AppRow(
                icon: CupertinoIcons.xmark_circle_fill,
                iconColor: AppColors.error,
                title: 'End free trial',
                destructive: true,
                onTap: lockedOut ? null : _cancel,
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            sub.canPayByCard
                ? 'Payment is taken by card on a secure Stripe page when you '
                      'confirm; StudyBuddy never sees your card number. '
                      'Subscriptions renew every month or every year, '
                      'depending on the billing you choose, until you cancel. '
                      'Cancel here at any time — paid features stay on until '
                      'the period you paid for ends.'
                : 'Payment is charged to your Apple ID when you confirm. '
                      'Subscriptions renew every month or every year, depending on the '
                      'billing you choose, unless cancelled at least 24 hours '
                      'before the period ends. Manage or cancel in your App Store '
                      'account settings.',
            style: AppTypography.caption,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppButton(
              label: 'Terms',
              style: AppButtonStyle.plain,
              expand: false,
              height: 44,
              onPressed: () => _showTerms(privacy: false),
            ),
            AppButton(
              label: 'Privacy',
              style: AppButtonStyle.plain,
              expand: false,
              height: 44,
              onPressed: () => _showTerms(privacy: true),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _notices(SubscriptionController sub, SubscriptionInfo info) {
    final out = <Widget>[];
    switch (info.status) {
      case SubscriptionStatus.grace:
        out.add(
          _Notice(
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            tone: AppTone.warning,
            text:
                '${info.paidByCard ? 'We couldn’t charge your card for' : 'Apple couldn’t renew'} your ${info.subscribedPlan?.label ?? ''} '
                'subscription. Update your payment method to keep it — your '
                'plan stays on until ${_date(info.expiresAt)}.',
            actionLabel: 'Update payment',
            onAction: _openApple,
          ),
        );
      case SubscriptionStatus.billingRetry:
        out.add(
          _Notice(
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            tone: AppTone.danger,
            text:
                'Your last renewal payment failed, so paid features are '
                'paused. Fix your payment method and they come back '
                'automatically.',
            actionLabel: 'Update payment',
            onAction: _openApple,
          ),
        );
      case SubscriptionStatus.revoked:
        out.add(
          const _Notice(
            icon: CupertinoIcons.info_circle_fill,
            tone: AppTone.neutral,
            text:
                'This purchase was refunded or revoked, so paid access has '
                'ended.',
          ),
        );
      case SubscriptionStatus.expired:
        out.add(
          _Notice(
            icon: CupertinoIcons.info_circle_fill,
            tone: AppTone.neutral,
            text:
                'Your ${info.subscribedPlan?.label ?? ''} subscription ended '
                'on ${_date(info.expiresAt)}. Subscribe again to get it back.',
          ),
        );
      case SubscriptionStatus.free when sub.trialJustEnded:
        out.add(
          _Notice(
            icon: CupertinoIcons.hourglass,
            tone: AppTone.warning,
            text:
                'Your ${info.trialDays}-day ${kTrialPlan.label} trial ended on '
                '${_date(info.trialEndsAt)}. Pick a plan to keep the extras.',
          ),
        );
      default:
        return out;
    }
    out.add(const SizedBox(height: AppSpacing.standard));
    return out;
  }
}

void _showSubscriptionTerms(BuildContext context, {required bool privacy}) {
  showAppSheet<void>(
    context,
    title: privacy ? 'Privacy Policy' : 'Subscription terms',
    builder: (_) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.md,
        AppSpacing.xl,
        AppSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line
              in privacy
                  ? const [
                      'Purchases in the iPhone app are handled by Apple. Card payments are handled by Stripe. We never see or store your card number or Apple ID details.',
                      'We keep your plan, trial dates and monthly AI usage on our server so your access follows you across devices.',
                      'We use Apple’s signed receipts and Stripe’s payment records only to confirm what you bought.',
                    ]
                  : [
                      _pricesSentence(),
                      'Payment is charged when you confirm the purchase: to your Apple ID in the iPhone app, or to your card on the web (processed by Stripe).',
                      'Your subscription renews automatically until you cancel. With the App Store, cancel at least 24 hours before the end of the current period.',
                      'Manage or cancel any time — in your App Store account settings, or on the plans screen if you paid by card. Paid features stay on until the period you paid for ends.',
                      'The $kTrialDays-day trial needs no payment method, is available once per person, and ends on its own.',
                      'Limits for each plan are shown on the plans screen. Higher-tier limits are subject to fair use.',
                    ])
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Text(line, style: AppTypography.body),
            ),
          LegalLink(privacy ? LegalDoc.privacy : LegalDoc.terms),
        ],
      ),
    ),
  );
}

// ───────────────────────────── Free-trial page ─────────────────────────────

/// Shown once, right after a new account is created and before the home
/// screen: "Start your 7-day FREE trial to continue".
///
/// The trial is created and timed by the server and belongs to the account, so
/// reinstalling the app or signing in on another phone never loses it and
/// never offers it twice. Skipping keeps the Free plan.
class TrialOfferScreen extends StatefulWidget {
  const TrialOfferScreen({super.key});

  @override
  State<TrialOfferScreen> createState() => _TrialOfferScreenState();
}

class _TrialOfferScreenState extends State<TrialOfferScreen> {
  _Busy _busy = _Busy.none;

  Future<void> _start() async {
    final app = AppScope.read(context);
    setState(() => _busy = _Busy.trial);
    final r = await app.subscription.startTrial();
    if (!mounted) return;
    setState(() => _busy = _Busy.none);
    if (r.ok) {
      AppToast.show(context, r.message ?? 'Your free trial has started.');
      app.dismissTrialOffer();
    } else {
      await showAppAlert(
        context,
        title: 'Couldn’t start the trial',
        message: r.message,
      );
    }
  }

  Future<void> _restore() async {
    final app = AppScope.read(context);
    setState(() => _busy = _Busy.restore);
    final r = await app.subscription.restore();
    if (!mounted) return;
    setState(() => _busy = _Busy.none);
    if (r.ok) {
      AppToast.show(context, r.message ?? 'Restored.');
      app.dismissTrialOffer();
    } else if (!r.canceled) {
      await showAppAlert(
        context,
        title: 'Nothing to restore',
        message: r.message,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final sub = app.subscription;
    final days = sub.info.trialDays;
    final limits = limitsFor(kTrialPlan);
    final working = _busy != _Busy.none;
    final steps = [
      (
        'Quizzes from your own notes',
        'Turn a PDF or a photo into practice questions in seconds.',
      ),
      (
        'More room to practise',
        '${limits.aiQuizzesPerMonth} AI quizzes a month, up to '
            '${limits.maxQuestionsPerQuiz} questions each, hard difficulty.',
      ),
      (
        'Your plan follows you',
        'It is saved to your account, so any phone you sign in on has it.',
      ),
    ];

    return GlassScaffold(
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  AppSpacing.section,
                  AppSpacing.xl,
                  AppSpacing.standard,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: 'Start your $days-day\n'),
                            TextSpan(
                              text: 'FREE',
                              style: TextStyle(color: AppColors.primaryDark),
                            ),
                            const TextSpan(text: ' trial.'),
                          ],
                        ),
                        style: AppTypography.largeTitle.copyWith(
                          fontSize: 34,
                          height: 1.12,
                          letterSpacing: -1,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Try everything in ${kTrialPlan.label}. When it ends you '
                      'stay on the Free plan unless you choose to subscribe.',
                      style: AppTypography.body.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    for (var i = 0; i < steps.length; i++)
                      _TrialStep(
                        title: steps[i].$1,
                        body: steps[i].$2,
                        last: i == steps.length - 1,
                      ),
                    const SizedBox(height: AppSpacing.xl),
                    GlassSurface(
                      tint: AppColors.primaryLight,
                      padding: const EdgeInsets.all(AppSpacing.standard),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const _CheckDot(size: 26),
                              const SizedBox(width: AppSpacing.md),
                              Expanded(
                                child: Text(
                                  '$days days of ${kTrialPlan.label}',
                                  style: AppTypography.headline,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              const AppPill('FREE', tone: AppTone.success),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Padding(
                            padding: const EdgeInsets.only(left: 38),
                            child: Text(
                              '\$0 today, then ${sub.priceFor(kTrialPlan)}/month '
                              'only if you keep ${kTrialPlan.label}.',
                              style: AppTypography.bodySecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.standard),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          CupertinoIcons.checkmark_alt,
                          size: 18,
                          color: AppColors.textPrimary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'No payment due now',
                            style: AppTypography.headline.copyWith(
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            AppBottomBar(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppButton(
                    label: 'Start my $days-day free trial',
                    icon: CupertinoIcons.sparkles,
                    loading: _busy == _Busy.trial,
                    onPressed: working ? null : _start,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  AppButton(
                    label: 'Continue with the Free plan',
                    style: AppButtonStyle.plain,
                    onPressed: working ? null : app.dismissTrialOffer,
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (sub.canPurchase)
                        AppButton(
                          label: 'Already purchased?',
                          style: AppButtonStyle.plain,
                          expand: false,
                          height: 40,
                          onPressed: working ? null : _restore,
                        ),
                      AppButton(
                        label: 'Terms',
                        style: AppButtonStyle.plain,
                        expand: false,
                        height: 40,
                        onPressed: () =>
                            _showSubscriptionTerms(context, privacy: false),
                      ),
                      AppButton(
                        label: 'Privacy',
                        style: AppButtonStyle.plain,
                        expand: false,
                        height: 40,
                        onPressed: () =>
                            _showSubscriptionTerms(context, privacy: true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckDot extends StatelessWidget {
  final double size;
  const _CheckDot({this.size = 28});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: AppColors.primary,
        shape: BoxShape.circle,
      ),
      child: Icon(
        CupertinoIcons.checkmark_alt,
        size: size * 0.6,
        color: const Color(0xFFFFFFFF),
      ),
    );
  }
}

/// One benefit on the trial page: a check on a rail that links it to the next.
class _TrialStep extends StatelessWidget {
  final String title;
  final String body;
  final bool last;
  const _TrialStep({
    required this.title,
    required this.body,
    required this.last,
  });

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                const _CheckDot(),
                if (last)
                  const Spacer()
                else
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: AppColors.primary.withValues(alpha: 0.35),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.standard),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTypography.title3),
                  const SizedBox(height: 2),
                  Text(body, style: AppTypography.bodySecondary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Pieces ─────────────────────────────

class _Notice extends StatelessWidget {
  final IconData icon;
  final String text;
  final AppTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _Notice({
    required this.icon,
    required this.text,
    required this.tone,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      AppTone.warning => AppColors.warning,
      AppTone.danger => AppColors.error,
      AppTone.info => AppColors.info,
      _ => AppColors.textSecondary,
    };
    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: Text(text, style: AppTypography.body)),
            ],
          ),
          if (actionLabel != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: AppButton(
                label: actionLabel!,
                style: AppButtonStyle.tinted,
                expand: false,
                height: 40,
                onPressed: onAction,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final SubscriptionInfo info;
  final DateTime now;
  const _StatusCard({required this.info, required this.now});

  @override
  Widget build(BuildContext context) {
    final (pill, tone) = _statusPill(info);
    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AppIconBadge(
                icon: CupertinoIcons.star_circle_fill,
                size: 40,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your plan', style: AppTypography.caption),
                    Text(info.planLabel, style: AppTypography.title3),
                  ],
                ),
              ),
              AppPill(pill, tone: tone),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            subscriptionSummary(info, now),
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.standard),
          const UsageMeter(),
        ],
      ),
    );
  }
}

class _TrialCard extends StatelessWidget {
  final int days;
  final bool loading;
  final VoidCallback? onStart;
  const _TrialCard({
    required this.days,
    required this.loading,
    required this.onStart,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      tint: AppColors.primaryLight,
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Try ${kTrialPlan.label} free for $days days',
            style: AppTypography.title3,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Full ${kTrialPlan.label} limits and features. No card needed, '
            'nothing to cancel — it simply ends after $days days. One trial '
            'per person.',
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.standard),
          AppButton(
            label: 'Start $days-day free trial',
            icon: CupertinoIcons.sparkles,
            loading: loading,
            onPressed: onStart,
          ),
        ],
      ),
    );
  }
}

/// Monthly / Yearly pill: a green thumb slides between two halves, and the
/// yearly half carries the saving as a small badge.
class _BillingToggle extends StatelessWidget {
  final BillingPeriod value;
  final int savePercent;
  final ValueChanged<BillingPeriod> onChanged;

  const _BillingToggle({
    required this.value,
    required this.savePercent,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final yearly = value == BillingPeriod.yearly;
    final still = MediaQuery.of(context).disableAnimations;
    final dur = still ? Duration.zero : const Duration(milliseconds: 220);

    Widget segment(BillingPeriod period) {
      final on = value == period;
      final fg = on ? CupertinoColors.white : AppColors.textPrimary;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: period == BillingPeriod.yearly && savePercent > 0
              ? '${period.label} billing, save $savePercent%'
              : '${period.label} billing',
          excludeSemantics: true,
          onTap: () => onChanged(period),
          child: AppTap(
            pressedOpacity: 0.8,
            onTap: () => onChanged(period),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: dur,
                      style: AppTypography.bodySecondary.copyWith(
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                      child: Text(period.label),
                    ),
                    if (period == BillingPeriod.yearly && savePercent > 0) ...[
                      const SizedBox(width: AppSpacing.sm),
                      AnimatedContainer(
                        duration: dur,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: on
                              ? CupertinoColors.white.withValues(alpha: 0.24)
                              : AppColors.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(AppRadius.full),
                        ),
                        child: Text(
                          'Save $savePercent%',
                          style: AppTypography.caption.copyWith(
                            fontWeight: FontWeight.w700,
                            color: on
                                ? CupertinoColors.white
                                : AppColors.primaryDark,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      height: 52,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.inkSoft,
        borderRadius: BorderRadius.circular(AppRadius.full),
        border: Border.all(color: AppColors.inkSoft),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: dur,
            curve: Curves.easeOutCubic,
            alignment: yearly ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      AppColors.accentGreen.withValues(alpha: 0.92),
                      AppColors.primary,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(AppRadius.full),
                  boxShadow: AppShadows.primaryGlow,
                ),
              ),
            ),
          ),
          Row(
            children: [
              segment(BillingPeriod.monthly),
              segment(BillingPeriod.yearly),
            ],
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final PlanInfo plan;
  final BillingPeriod period;
  final String price;
  final SubscriptionInfo info;
  final bool canPurchase;
  final bool canStartTrial;
  final bool buying;
  final bool disabled;
  final VoidCallback onBuy;

  const _PlanCard({
    required this.plan,
    required this.period,
    required this.price,
    required this.info,
    required this.canPurchase,
    required this.canStartTrial,
    required this.buying,
    required this.disabled,
    required this.onBuy,
  });

  /// The plan the main button should stand out for: the one the free trial
  /// grants, else the cheapest paid plan.
  static bool _isFeatured(PlanId id) {
    final paid = activePaidPlans();
    if (paid.isEmpty) return false;
    final trial = paid.where((p) => p.id == kTrialPlan);
    return (trial.isNotEmpty ? trial.first : paid.first).id == id;
  }

  @override
  Widget build(BuildContext context) {
    final id = plan.id;
    final current = info.plan == id;
    final held = info.isSubscriber ? info.plan : null;
    final pending = info.pendingPlan == id && info.isSubscriber;

    Widget? action;
    if (id.isPaid) {
      if (held == id && (info.billing ?? period) == period) {
        action = const AppButton(
          label: 'Current plan',
          style: AppButtonStyle.tinted,
          onPressed: null,
        );
      } else if (pending) {
        action = AppButton(
          label: 'Starts ${_date(info.expiresAt)}',
          style: AppButtonStyle.tinted,
          onPressed: null,
        );
      } else if (!canPurchase) {
        action = const AppButton(
          label: 'Subscribe on iPhone',
          style: AppButtonStyle.outline,
          onPressed: null,
        );
      } else {
        final label = held == null
            ? 'Subscribe to ${plan.name}'
            : held == id
            ? 'Switch to ${period.label.toLowerCase()} billing'
            : plan.rank > held.rank
            ? 'Upgrade to ${plan.name}'
            : 'Switch to ${plan.name}';
        action = AppButton(
          label: label,
          style: _isFeatured(id) && held == null
              ? AppButtonStyle.filled
              : AppButtonStyle.outline,
          loading: buying,
          onPressed: disabled ? null : onBuy,
        );
      }
    }

    final badge = current
        ? const AppPill('Current', tone: AppTone.success)
        : id.isPaid && activePaidPlans().length > 1 && isTopPlan(id)
        ? const AppPill('Highest limits', tone: AppTone.info)
        : null;

    final yearly = id.isPaid && period == BillingPeriod.yearly;
    final bullets = planBullets(plan);

    return Semantics(
      container: true,
      label: '${plan.name} plan, $price${id.isPaid ? ' per ${period.unit}' : ''}',
      child: Container(
        foregroundDecoration: current
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.card),
                border: Border.all(color: AppColors.primary, width: 1.5),
              )
            : null,
        child: GlassSurface(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Flexible(
                    child: Text(
                      plan.name,
                      style: AppTypography.title2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Spacer(),
                  ?badge,
                ],
              ),
              if (plan.description.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(plan.description, style: AppTypography.bodySecondary),
              ],
              const SizedBox(height: AppSpacing.xs),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    price,
                    style: AppTypography.largeTitle.copyWith(fontSize: 30),
                  ),
                  if (id.isPaid) ...[
                    const SizedBox(width: 4),
                    Text(
                      '/ ${period.unit}',
                      style: AppTypography.bodySecondary,
                    ),
                  ],
                ],
              ),
              if (yearly && plan.yearlySavingsPercent > 0) ...[
                const SizedBox(height: 2),
                Text(
                  price == plan.priceLabelFor(period)
                      ? '${plan.yearlyPerMonthLabel} a month · save ${plan.yearlySavingsPercent}%'
                      : 'Billed yearly · save ${plan.yearlySavingsPercent}%',
                  style: AppTypography.footnote.copyWith(
                    color: AppColors.primaryDark,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.standard),
              for (final line in bullets)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2, right: AppSpacing.sm),
                        child: Icon(
                          CupertinoIcons.checkmark_alt,
                          size: 16,
                          color: AppColors.primary,
                        ),
                      ),
                      Expanded(child: Text(line, style: AppTypography.body)),
                    ],
                  ),
                ),
              if (action != null) ...[
                const SizedBox(height: AppSpacing.xs),
                action,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Limits side by side, one column per plan on offer. Up to three columns fit
/// a 360 px phone; with more the table scrolls sideways.
class _Comparison extends StatelessWidget {
  final PlanId current;
  const _Comparison({required this.current});

  static const double _col = 58;
  static const double _labelMin = 112;

  List<(String, List<Object>)> _rows(List<PlanLimits> l) {
    List<Object> all(Object Function(PlanLimits) f) => [
      for (final x in l) f(x),
    ];
    return [
      ('AI quizzes / month', all((x) => _num(x.aiQuizzesPerMonth))),
      ('AI requests / day', all((x) => _num(x.aiRequestsPerDay))),
      ('Questions per quiz', all((x) => '${x.maxQuestionsPerQuiz}')),
      ('Files per quiz', all((x) => '${x.maxFilesPerQuiz}')),
      ('PDF size', all((x) => '${x.maxPdfMb} MB')),
      ('Image size', all((x) => '${x.maxImageMb} MB')),
      ('Text read', all((x) => '${x.maxContextChars ~/ 1000}K')),
      ('Hard difficulty', all((x) => x.hardDifficulty)),
      ('New questions', all((x) => x.canRegenerate)),
      ('Saved quizzes', all((x) => _num(x.maxSavedQuizzes))),
      ('Library items', all((x) => _num(x.maxLibraryDocs))),
      ('Ad-free', all((x) => x.adFree)),
      ('Priority AI', all((x) => x.priorityAi)),
    ];
  }

  Widget _cell(Object v) {
    if (v is bool) {
      return Icon(
        v ? CupertinoIcons.checkmark_alt : CupertinoIcons.minus,
        size: 16,
        color: v ? AppColors.primary : AppColors.textMuted,
      );
    }
    return Text(
      v as String,
      textAlign: TextAlign.center,
      maxLines: 1,
      style: AppTypography.footnote.copyWith(
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plans = [
      for (final p in kPlans.values)
        if (p.active) p,
    ];
    final rows = _rows([for (final p in plans) p.limits]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: AppSpacing.sm),
          child: Text(
            'COMPARE PLANS',
            style: AppTypography.caption.copyWith(
              letterSpacing: 0.4,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        GlassSurface(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.standard,
            vertical: AppSpacing.sm,
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final needed = _labelMin + plans.length * _col;
              final scrolls = needed > box.maxWidth;

              Widget labelCell(Widget child) => scrolls
                  ? SizedBox(width: _labelMin, child: child)
                  : Expanded(child: child);

              final table = Column(
                children: [
                  SizedBox(
                    height: 36,
                    child: Row(
                      children: [
                        labelCell(const SizedBox.shrink()),
                        for (final p in plans)
                          SizedBox(
                            width: _col,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  p.name,
                                  maxLines: 1,
                                  style: AppTypography.footnote.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: p.id == current
                                        ? AppColors.primaryDark
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (final r in rows) ...[
                    SizedBox(
                      height: 0.5,
                      child: ColoredBox(color: AppColors.glassEdge),
                    ),
                    SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          labelCell(
                            Text(
                              r.$1,
                              style: AppTypography.footnote.copyWith(
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          for (final v in r.$2)
                            SizedBox(
                              width: _col,
                              child: Center(child: _cell(v)),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
              if (!scrolls) return table;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: needed, child: table),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 4, top: AppSpacing.sm),
          child: Text(
            'Top-tier limits are generous and subject to fair use.',
            style: AppTypography.caption,
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── Trial-ended prompt ─────────────────────────

/// Offers the plans once, right after a free trial runs out (whether the app
/// was open at the time or opened later). Wrap the signed-in shell in it.
class TrialEndedPromptHost extends StatefulWidget {
  final Widget child;
  const TrialEndedPromptHost({super.key, required this.child});

  /// Set while the user is ending the trial themselves, so that is not
  /// answered with an upsell.
  static bool suppress = false;

  static const _prefsKey = 'trial_prompt_shown_v1';
  static final Set<String> _handled = {};

  static String? _keyOf(SubscriptionInfo i) =>
      i.trialEndsAt?.toUtc().toIso8601String();

  static Future<void> markHandled(SubscriptionInfo info) async {
    final key = _keyOf(info);
    if (key == null) return;
    _handled.add(key);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, key);
    } catch (_) {
      // Without storage the prompt can reappear after a restart; acceptable.
    }
  }

  @override
  State<TrialEndedPromptHost> createState() => _TrialEndedPromptHostState();
}

class _TrialEndedPromptHostState extends State<TrialEndedPromptHost>
    with WidgetsBindingObserver {
  SubscriptionController? _watched;
  StreamSubscription<ActionResult>? _results;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sub = AppScope.of(context).subscription;
    if (identical(sub, _watched)) return;
    _results?.cancel();
    _watched = sub;
    _results = sub.checkoutResults.listen(_onCheckoutPaid);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _results?.cancel();
    super.dispose();
  }

  /// Back from the card payment page (another app or browser): look it up.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_watched?.confirmCheckout());
      // Plans may have changed in the admin panel while the app was away.
      unawaited(_watched?.refreshIfStale());
    }
  }

  void _onCheckoutPaid(ActionResult r) {
    if (!mounted) return;
    showAppAlert(context, title: 'Payment received', message: r.message);
  }

  Future<void> _maybePrompt(SubscriptionController sub) async {
    if (!mounted || TrialEndedPromptHost.suppress) return;
    if (!sub.loaded || !sub.trialJustEnded) return;
    final info = sub.info;
    final key = TrialEndedPromptHost._keyOf(info);
    if (key == null || TrialEndedPromptHost._handled.contains(key)) return;
    TrialEndedPromptHost._handled.add(key); // never two prompts at once
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(TrialEndedPromptHost._prefsKey) == key) return;
    } catch (_) {
      // Storage unavailable: show it this session only.
    }
    await TrialEndedPromptHost.markHandled(info);
    if (!mounted || TrialEndedPromptHost.suppress) return;
    await showPaywall(
      context,
      reason:
          'Your ${info.trialDays}-day ${kTrialPlan.label} trial has ended. '
          'Choose a plan to keep hard questions, bigger uploads and more '
          'AI quizzes.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final sub = AppScope.of(context).subscription;
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePrompt(sub));
    return widget.child;
  }
}

/// "Starter ($3 a month or $30 a year) and Pro ($5 a month) are auto-renewing
/// subscriptions." built from the plans on offer.
String _pricesSentence() {
  final parts = [
    for (final p in activePaidPlans())
      '${p.name} (\$${p.priceUsdMonthly} a month'
          '${p.priceUsdYearly > 0 ? ' or \$${p.priceUsdYearly} a year' : ''})',
  ];
  if (parts.isEmpty) return 'Paid plans are auto-renewing subscriptions.';
  final list = parts.length == 1
      ? parts.first
      : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
  return '$list ${parts.length == 1 ? 'is an auto-renewing subscription' : 'are auto-renewing subscriptions'}.';
}
