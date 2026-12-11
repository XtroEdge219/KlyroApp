import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import 'plan_catalog.dart';
import 'store_gateway.dart';
import 'subscription_backend.dart';
import 'subscription_models.dart';

/// How a purchase, restore or trial action ended.
class ActionResult {
  final bool ok;
  final String? message;
  final bool canceled;

  /// Waiting on someone else (Ask to Buy approval).
  final bool pending;

  const ActionResult.success([this.message])
    : ok = true,
      canceled = false,
      pending = false;
  const ActionResult.failure(this.message)
    : ok = false,
      canceled = false,
      pending = false;
  const ActionResult.canceled()
    : ok = false,
      canceled = true,
      pending = false,
      message = null;
  const ActionResult.pending(this.message)
    : ok = false,
      canceled = false,
      pending = true;
}

/// Opens a URL outside the app (card checkout, billing page, Apple's
/// subscription page). On the web it should navigate the current tab.
typedef UrlOpener = Future<bool> Function(Uri uri);

/// Owns the signed-in user's plan: loads it, runs the trial, drives App Store
/// and card purchases through the server, and answers "what may this user do?".
///
/// Access is never granted from the device alone. A purchase only counts once
/// the server has verified Apple's signature (or looked the card payment up at
/// Stripe); the trial is created and timed by the server.
class SubscriptionController extends ChangeNotifier {
  SubscriptionController({
    required SubscriptionBackend backend,
    StoreGateway? store,
    DateTime Function()? clock,
    UrlOpener? openUrl,
  }) : // ignore: prefer_initializing_formals
       _backend = backend,
       _store = store ?? const UnavailableStoreGateway(),
       _clock = clock ?? DateTime.now,
       // ignore: prefer_initializing_formals
       _openUrl = openUrl {
    _storeSub = _store.events.listen(_onStoreEvent);
  }

  /// Offline controller that behaves like [plan] without a server — tests and
  /// the screen catalog only.
  factory SubscriptionController.preview(
    PlanId plan, {
    DateTime Function()? clock,
  }) {
    final c = SubscriptionController(
      backend: LocalSubscriptionBackend(clock: clock, preview: plan),
      clock: clock,
    );
    unawaited(c.refresh());
    return c;
  }

  final SubscriptionBackend _backend;
  final StoreGateway _store;
  final DateTime Function() _clock;
  final UrlOpener? _openUrl;
  StreamSubscription<StoreEvent>? _storeSub;
  Timer? _boundary;

  SubscriptionInfo _raw = SubscriptionInfo.initial();
  bool _loaded = false;
  bool _active = false;
  bool _disposed = false;
  Map<String, StoreProduct> _products = const {};
  final List<StoreEvent> _backlog = [];

  PlanId? _buying;
  bool _working = false;
  bool _pendingApproval = false;
  Completer<ActionResult>? _purchase;

  static const _pendingKey = 'card_checkout_pending_v1';
  static const _pendingTtl = Duration(days: 2);
  final StreamController<ActionResult> _checkoutResults =
      StreamController.broadcast();
  bool _confirming = false;

  // ───────────── What the UI reads ─────────────

  /// The plan at this moment (the trial or paid period may have just ended).
  SubscriptionInfo get info => _raw.resolve(_clock());
  PlanId get plan => info.plan;
  PlanLimits get limits => info.limits;
  DateTime get now => _clock();

  /// False until the first answer from the server for this session.
  bool get loaded => _loaded;

  /// A purchase, restore or trial request is in flight.
  bool get busy => _working || _buying != null;
  PlanId? get buying => _buying;
  bool get awaitingApproval => _pendingApproval;

  /// Paying with an App Store account (iPhone/iPad, signed in).
  bool get _canPayByStore => _store.isSupported && _backend.canVerifyPurchases;

  /// Paying by card: the server has Stripe set up, and this is not the iOS app
  /// (App Store rules) unless the user already pays by card.
  bool get canPayByCard =>
      _backend.canVerifyPurchases &&
      _raw.stripeEnabled &&
      (!_store.isSupported || (info.isSubscriber && info.paidByCard));

  /// Real money can be spent: by App Store on iPhone/iPad, or by card elsewhere.
  bool get canPurchase => _canPayByStore || canPayByCard;

  /// Fires when a card payment that was started earlier (possibly before the
  /// app was reopened) has been confirmed.
  Stream<ActionResult> get checkoutResults => _checkoutResults.stream;

  Map<String, StoreProduct> get products => _products;

  /// Price text for [p] in the user's own currency, falling back to the list price.
  String priceFor(PlanId p, [BillingPeriod period = BillingPeriod.monthly]) {
    final plan = kPlans[p];
    if (plan == null) return '';
    final id = plan.productFor(period);
    final store = id == null ? null : _products[id];
    return store?.price ?? plan.priceLabelFor(period);
  }

  /// A free-trial offer should be shown.
  /// False when the admin set the trial plan to Free (trial switched off).
  bool get canStartTrial =>
      info.trialEligible && !info.onTrial && kTrialPlan.isPaid;

  /// The trial ended and the user has not subscribed: time to offer an upgrade.
  bool get trialJustEnded =>
      info.status == SubscriptionStatus.free &&
      info.trialUsedUp &&
      info.subscribedPlan == null;

  // ───────────── Limits the app enforces ─────────────

  bool allowsQuestions(int n) => n <= limits.maxQuestionsPerQuiz;
  bool get allowsHard => limits.hardDifficulty;
  bool get allowsRegenerate => limits.canRegenerate;
  UsageInfo get usage => info.usage;

  // ───────────── Session lifecycle ─────────────

  /// Takes the state the server sent with the sign-in data.
  void apply(Map<String, Object?> json) {
    _set(SubscriptionInfo.fromJson(json, received: DateTime.now()));
  }

  /// Starts listening to the App Store and loads prices. Call once the user is
  /// signed in and [apply]/[refresh] has run.
  Future<void> attach() async {
    _active = true;
    _store.start();
    final backlog = List.of(_backlog);
    _backlog.clear();
    for (final e in backlog) {
      unawaited(_onStoreEvent(e));
    }
    unawaited(_loadProducts());
    unawaited(_syncEntitlements());
    unawaited(confirmCheckout());
  }

  /// Forgets everything about the previous user.
  void reset() {
    _active = false;
    _loaded = false;
    _raw = SubscriptionInfo.initial();
    _boundary?.cancel();
    _backlog.clear();
    _buying = null;
    _working = false;
    _pendingApproval = false;
    _purchase?.complete(const ActionResult.canceled());
    _purchase = null;
    unawaited(_clearPending());
    _notify();
  }

  /// Re-reads the plan from the server. Returns false when it could not.
  Future<bool> refresh() async {
    try {
      _set(await _backend.fetch());
      _lastFetch = DateTime.now();
      return true;
    } on ApiException {
      return false;
    }
  }

  DateTime? _lastFetch;

  /// Quietly re-reads the plan (and with it the plan catalogue the admin may
  /// have changed) when signed in and the last read is older than [maxAge].
  /// Never throws; for app resume.
  Future<void> refreshIfStale({
    Duration maxAge = const Duration(seconds: 20),
  }) async {
    if (!_active || _disposed) return;
    final last = _lastFetch;
    if (last != null && DateTime.now().difference(last) < maxAge) return;
    try {
      await refresh();
    } catch (_) {
      // Next resume tries again.
    }
  }

  Future<void> _loadProducts() async {
    try {
      final found = await _store.loadProducts(kProductIds);
      if (found.isNotEmpty && !_disposed) {
        _products = found;
        _notify();
      }
    } catch (_) {
      // Prices fall back to the list price; buying reports its own error.
    }
  }

  /// Quietly applies purchases the device holds that the server may not know
  /// about yet (a renewal while the app was closed, an approved Ask to Buy).
  Future<void> _syncEntitlements() async {
    if (!_canPayByStore) return;
    try {
      final held = await _store.currentEntitlements();
      if (held.isEmpty || _disposed || !_active) return;
      _set(await _backend.restore(held));
    } catch (_) {
      // Not worth interrupting the user; an explicit Restore reports errors.
    }
  }

  // ───────────── Trial ─────────────

  Future<ActionResult> startTrial() => _run(() async {
    _set(await _backend.startTrial());
    return ActionResult.success(
      'Your ${info.trialDays}-day trial of ${kTrialPlan.label} has started.',
    );
  });

  Future<ActionResult> cancelTrial() => _run(() async {
    _set(await _backend.cancelTrial());
    return const ActionResult.success('Your trial has ended.');
  });

  // ───────────── Purchases ─────────────

  /// Buys (or switches to) [target], billed every [period] — through the App
  /// Store on iPhone/iPad, by card (Stripe Checkout) everywhere else.
  Future<ActionResult> purchase(
    PlanId target, {
    BillingPeriod period = BillingPeriod.monthly,
  }) async {
    if (!target.isPaid) {
      return const ActionResult.failure('Choose a paid plan.');
    }
    if (!canPurchase) {
      return const ActionResult.failure(
        'Subscriptions can be started in the StudyBuddy iPhone app.',
      );
    }
    final offer = kPlans[target];
    if (offer == null || !offer.active) {
      return const ActionResult.failure(
        'This plan isn’t available any more. Pull down to refresh the plans.',
      );
    }
    if (busy) return const ActionResult.failure('Another request is running.');
    if (canPayByCard) return _purchaseByCard(target, period);
    final productId = offer.productFor(period);
    if (productId == null) {
      return const ActionResult.failure(
        'This plan isn’t available for that billing period.',
      );
    }
    _buying = target;
    _pendingApproval = false;
    _notify();
    try {
      if (_raw.appAccountToken == null && !await refresh()) {
        return const ActionResult.failure(
          'Can’t reach StudyBuddy. Check your connection and try again.',
        );
      }
      final token = _raw.appAccountToken;
      if (token == null) {
        return const ActionResult.failure('Sign in again to subscribe.');
      }
      if (!_products.containsKey(productId)) await _loadProducts();
      if (!_products.containsKey(productId)) {
        return const ActionResult.failure(
          'This plan isn’t available in the App Store right now. Try again later.',
        );
      }
      final done = _purchase = Completer<ActionResult>();
      await _store.buy(productId, accountToken: token);
      return await done.future.timeout(
        const Duration(minutes: 15),
        onTimeout: () => const ActionResult.failure(
          'The purchase didn’t finish. If you were charged, tap Restore Purchases.',
        ),
      );
    } on StateError catch (e) {
      return ActionResult.failure(e.message);
    } catch (_) {
      return const ActionResult.failure(
        'The App Store couldn’t start the purchase. Try again.',
      );
    } finally {
      _purchase = null;
      _buying = null;
      _notify();
    }
  }

  // ───────────── Card payments (Stripe) ─────────────

  /// Where Stripe sends the browser back to. Only meaningful on the web, where
  /// checkout replaces the app's tab; elsewhere the server shows its own page.
  String? _returnUrl() {
    if (!kIsWeb) return null;
    final b = Uri.base;
    return Uri(
      scheme: b.scheme,
      host: b.host,
      port: b.hasPort ? b.port : null,
      path: b.path.isEmpty ? '/' : b.path,
    ).toString();
  }

  Future<ActionResult> _purchaseByCard(
    PlanId target,
    BillingPeriod period,
  ) async {
    _buying = target;
    _pendingApproval = false;
    _notify();
    try {
      final start = await _backend.cardCheckout(
        target,
        period,
        returnUrl: _returnUrl(),
      );
      final switched = start.info;
      if (switched != null) {
        // Already paying by card: the plan changed on the spot.
        _set(switched);
        return ActionResult.success(
          info.plan == target
              ? 'You’re on ${target.label}.'
              : 'Your plan was updated.',
        );
      }
      await _savePending(start.sessionId!);
      final opener = _openUrl;
      var opened = false;
      try {
        opened = opener != null && await opener(start.url!);
      } catch (_) {}
      if (!opened) {
        await _clearPending();
        return const ActionResult.failure(
          'The payment page couldn’t be opened. Try again.',
        );
      }
      return const ActionResult.pending(
        'Finish paying on the secure payment page. Your plan unlocks as soon '
        'as the payment goes through.',
      );
    } on ApiException catch (e) {
      return ActionResult.failure(e.message);
    } catch (_) {
      return const ActionResult.failure(
        'The payment couldn’t be started. Try again.',
      );
    } finally {
      _buying = null;
      _notify();
    }
  }

  Future<void> _savePending(String sessionId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _pendingKey,
        '$sessionId|${_clock().millisecondsSinceEpoch}',
      );
    } catch (_) {
      // Without storage the plan still unlocks via the server's webhook.
    }
  }

  Future<void> _clearPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pendingKey);
    } catch (_) {}
  }

  /// Looks up a card checkout that was started earlier and unlocks the plan if
  /// it was paid. Safe to call any time (sign-in, app resume): does nothing
  /// when there is no checkout waiting.
  Future<void> confirmCheckout() async {
    if (_confirming || !_active || !_backend.canVerifyPurchases) return;
    _confirming = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_pendingKey);
      if (saved == null) return;
      final parts = saved.split('|');
      final startedMs = parts.length > 1 ? int.tryParse(parts[1]) : null;
      if (startedMs != null &&
          _clock().difference(DateTime.fromMillisecondsSinceEpoch(startedMs)) >
              _pendingTtl) {
        await prefs.remove(_pendingKey);
        return;
      }
      try {
        final r = await _backend.cardConfirm(parts.first);
        if (_disposed) return;
        _set(r.info);
        if (r.paid) {
          await prefs.remove(_pendingKey);
          if (info.plan.isPaid) {
            _checkoutResults.add(
              ActionResult.success('You’re on ${info.plan.label}. Thank you!'),
            );
          }
        } else if (r.status == 'expired') {
          await prefs.remove(_pendingKey);
        }
      } on ApiException catch (e) {
        // Keep it for later only when the problem is ours or the network's.
        if (!e.network && (e.status ?? 0) < 500) {
          await prefs.remove(_pendingKey);
        }
      }
    } catch (_) {
      // Nothing to confirm right now.
    } finally {
      _confirming = false;
    }
  }

  /// Turns renewal of a card subscription off or back on. Access continues to
  /// the end of the paid period either way.
  Future<ActionResult> setCardRenewal(bool renew) => _run(() async {
    _set(await _backend.cardSetRenewal(renew));
    return ActionResult.success(
      renew
          ? 'Renewal is back on.'
          : 'Your plan won’t renew. You keep it until the end of the period.',
    );
  });

  Future<void> _onStoreEvent(StoreEvent e) async {
    if (_disposed) return;
    switch (e.kind) {
      case StoreEventKind.pending:
        _pendingApproval = true;
        _notify();
        _purchase?.complete(
          const ActionResult.pending(
            'Waiting for approval. Your plan unlocks as soon as it is approved.',
          ),
        );
      case StoreEventKind.canceled:
        _purchase?.complete(const ActionResult.canceled());
      case StoreEventKind.failed:
        _purchase?.complete(
          ActionResult.failure(
            e.message ?? 'The purchase could not be completed.',
          ),
        );
      case StoreEventKind.purchased:
        if (!_active) {
          _backlog.add(e); // delivered once a user is signed in
          return;
        }
        await _deliver(e);
    }
  }

  /// A purchase only counts after the server has checked Apple's signature.
  Future<void> _deliver(StoreEvent e) async {
    final jws = e.signedTransaction;
    if (jws == null || jws.isEmpty) return;
    _pendingApproval = false;
    try {
      _set(await _backend.verify(jws));
      await _store.finish(e);
      final bought = planForProduct(e.productId);
      _purchase?.complete(
        info.plan.isPaid
            ? ActionResult.success(
                'You’re on ${bought?.label ?? info.plan.label}. Thank you!',
              )
            : const ActionResult.failure(
                'The App Store confirmed the purchase but it is not active yet.',
              ),
      );
    } on ApiException catch (err) {
      if (err.network || (err.status ?? 0) >= 500) {
        // Leave the transaction unfinished so the App Store redelivers it.
        _purchase?.complete(
          const ActionResult.failure(
            'Your purchase went through, but we couldn’t confirm it yet. '
            'It will unlock automatically — or tap Restore Purchases.',
          ),
        );
      } else {
        await _store.finish(e);
        _purchase?.complete(ActionResult.failure(err.message));
      }
    }
  }

  Future<ActionResult> restore() => _run(() async {
    if (!_canPayByStore) {
      return const ActionResult.failure(
        'Restoring purchases works in the StudyBuddy iPhone app.',
      );
    }
    final held = await _store.restore();
    if (held.isEmpty) {
      await refresh();
      return const ActionResult.failure(
        'No active subscription was found for this Apple ID.',
      );
    }
    _set(await _backend.restore(held));
    return info.plan.isPaid && info.status != SubscriptionStatus.trial
        ? ActionResult.success('Restored your ${info.plan.label} plan.')
        : const ActionResult.failure(
            'No active subscription was found for this Apple ID.',
          );
  });

  /// Opens where the plan is managed: the card/invoices page for card
  /// subscribers, Apple's subscription page otherwise (Apple does not allow
  /// apps to cancel a subscription themselves).
  Future<bool> manage() async {
    final opener = _openUrl;
    if (opener == null) return false;
    try {
      if (_raw.paidByCard) {
        return await opener(
          await _backend.cardPortal(returnUrl: _returnUrl()),
        );
      }
      return await opener(Uri.parse(_raw.manageUrl));
    } catch (_) {
      return false;
    }
  }

  // ───────────── AI generation allowance ─────────────

  /// Counts one generation against the monthly allowance. Throws
  /// [PlanLimitException] when the plan does not allow it.
  Future<GenerationTicket> reserveGeneration({
    required int questionCount,
    required int difficulty,
    required List<UploadSpec> files,
    bool regenerate = false,
    bool questionSet = false,
  }) async {
    try {
      final ticket = await _backend.reserve(
        questionCount: questionCount,
        difficulty: difficulty,
        files: files,
        regenerate: regenerate,
        questionSet: questionSet,
      );
      _set(
        _raw.copyWith(
          usage: UsageInfo(
            used: _raw.usage.used + 1,
            limit: _raw.usage.limit,
            resetsAt: _raw.usage.resetsAt,
          ),
        ),
        keepLoaded: true,
      );
      return ticket;
    } on PlanLimitException {
      // The device may be out of date (trial ended, plan changed elsewhere).
      unawaited(refresh());
      rethrow;
    }
  }

  /// Gives a generation back (the quiz could not be built).
  Future<void> releaseGeneration(GenerationTicket ticket) async {
    await _backend.release(ticket);
    if (_disposed) return;
    final used = _raw.usage.used;
    _set(
      _raw.copyWith(
        usage: UsageInfo(
          used: used > 0 ? used - 1 : 0,
          limit: _raw.usage.limit,
          resetsAt: _raw.usage.resetsAt,
        ),
      ),
      keepLoaded: true,
    );
  }

  // ───────────── Internals ─────────────

  Future<ActionResult> _run(Future<ActionResult> Function() body) async {
    if (_working)
      return const ActionResult.failure('Another request is running.');
    _working = true;
    _notify();
    try {
      return await body();
    } on ApiException catch (e) {
      return ActionResult.failure(e.message);
    } catch (_) {
      return const ActionResult.failure('Something went wrong. Try again.');
    } finally {
      _working = false;
      _notify();
    }
  }

  void _set(SubscriptionInfo next, {bool keepLoaded = false}) {
    if (_disposed) return;
    _raw = next;
    if (!keepLoaded) _loaded = true;
    _scheduleBoundary();
    _notify();
  }

  /// Wakes the UI at the exact moment access ends, so locked features lock and
  /// the upgrade prompt appears without waiting for a restart.
  void _scheduleBoundary() {
    _boundary?.cancel();
    final end = _raw.nextBoundary;
    if (end == null) return;
    final at = _clock().toUtc().add(_raw.clockOffset);
    var wait = end.difference(at) + const Duration(seconds: 1);
    if (wait.isNegative) wait = Duration.zero;
    const cap = Duration(hours: 6); // also keeps web's 32-bit timer limit safe
    final delay = wait > cap ? cap : wait;
    _boundary = Timer(delay, () {
      if (_disposed) return;
      _notify();
      if (_active && wait <= cap) unawaited(refresh());
      if (wait > cap) _scheduleBoundary();
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _boundary?.cancel();
    _storeSub?.cancel();
    _checkoutResults.close();
    _store.dispose();
    super.dispose();
  }
}
