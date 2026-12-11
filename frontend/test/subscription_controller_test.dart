import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/subscription/plan_catalog.dart';
import 'package:studybuddy/core/services/subscription/store_gateway.dart';
import 'package:studybuddy/core/services/subscription/subscription_backend.dart';
import 'package:studybuddy/core/services/subscription/subscription_controller.dart';
import 'package:studybuddy/core/services/subscription/subscription_models.dart';

import 'fake_card_payments.dart';

/// A clock the test moves by hand.
class _Clock {
  DateTime now = DateTime.utc(2027, 1, 10, 9);
  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

/// A server stand-in whose answers the test scripts. [verify] is where Apple's
/// signature check would happen, so tests decide what the "server" concludes.
class _FakeServer with NoCardPayments implements SubscriptionBackend {
  _FakeServer(this.clock);
  final _Clock clock;

  PlanId plan = PlanId.free;
  SubscriptionStatus status = SubscriptionStatus.free;
  DateTime? expires;
  final List<String> verified = [];
  final List<List<String>> restored = [];
  Object? verifyError;
  PlanId? Function(String jws)? grants;

  @override
  bool get canVerifyPurchases => true;

  SubscriptionInfo _view() => SubscriptionInfo.fromJson({
    'plan': plan.name,
    'status': status.name == 'billingRetry' ? 'billing_retry' : status.name,
    'limits': limitsFor(plan).toJson(),
    'usage': {
      'used': 0,
      'limit': limitsFor(plan).aiQuizzesPerMonth,
      'resetsAt': '2027-02-01T00:00:00Z',
    },
    'subscription': {
      'plan': plan.isPaid ? plan.name : null,
      'autoRenew': plan.isPaid,
      'expiresAt': expires?.toIso8601String(),
    },
    'trial': {'eligible': true, 'days': 7},
    'appAccountToken': '11111111-2222-3333-4444-555555555555',
    'serverTime': clock.now.toIso8601String(),
  }, received: clock.now);

  @override
  Future<SubscriptionInfo> fetch() async => _view();

  @override
  Future<SubscriptionInfo> startTrial() async => _view();

  @override
  Future<SubscriptionInfo> cancelTrial() async => _view();

  @override
  Future<SubscriptionInfo> verify(String signedTransaction) async {
    verified.add(signedTransaction);
    final err = verifyError;
    if (err != null) throw err;
    final granted = grants?.call(signedTransaction);
    if (granted != null) {
      plan = granted;
      status = SubscriptionStatus.active;
      expires = clock.now.add(const Duration(days: 30));
    }
    return _view();
  }

  @override
  Future<SubscriptionInfo> restore(List<String> signedTransactions) async {
    restored.add(signedTransactions);
    for (final t in signedTransactions) {
      final granted = grants?.call(t);
      if (granted != null) {
        plan = granted;
        status = SubscriptionStatus.active;
        expires = clock.now.add(const Duration(days: 30));
      }
    }
    return _view();
  }

  @override
  Future<GenerationTicket> reserve({
    required int questionCount,
    required int difficulty,
    required List<UploadSpec> files,
    bool regenerate = false,
    bool questionSet = false,
  }) async => const GenerationTicket('t1');

  @override
  Future<void> release(GenerationTicket ticket) async {}
}

/// An App Store stand-in: tests choose what the purchase sheet "does".
class _FakeStore implements StoreGateway {
  final StreamController<StoreEvent> _events = StreamController.broadcast();
  final List<StoreEvent> finished = [];
  final List<String> bought = [];
  final List<String> entitlements = [];
  void Function(String productId)? onBuy;
  bool supported = true;

  @override
  bool get isSupported => supported;

  @override
  Stream<StoreEvent> get events => _events.stream;

  void emit(StoreEvent e) => _events.add(e);

  @override
  void start() {}

  @override
  Future<Map<String, StoreProduct>> loadProducts(Set<String> ids) async => {
    for (final id in ids)
      id: StoreProduct(
        id: id,
        title: id,
        price: id.contains('pro') ? '£2.99' : '£4.99',
        currencyCode: 'GBP',
      ),
  };

  @override
  Future<void> buy(String productId, {required String accountToken}) async {
    bought.add('$productId|$accountToken');
    onBuy?.call(productId);
  }

  @override
  Future<List<String>> restore() async => List.of(entitlements);

  @override
  Future<List<String>> currentEntitlements() async => List.of(entitlements);

  @override
  Future<void> finish(StoreEvent event) async => finished.add(event);

  @override
  void dispose() => _events.close();
}

const _proId = 'com.studybuddy.studybuddy.pro.monthly';
const _maxId = 'com.studybuddy.studybuddy.max.monthly';
const _proYearId = 'com.studybuddy.studybuddy.pro.yearly';
const _maxYearId = 'com.studybuddy.studybuddy.max.yearly';

StoreEvent _purchased(String productId, [String jws = 'JWS']) => StoreEvent(
  kind: StoreEventKind.purchased,
  productId: productId,
  signedTransaction: '$jws:$productId',
);

Future<void> _pump() => Future<void>.delayed(Duration.zero);

void main() {
  group('plan catalog', () {
    test('kPlans mirrors ../backend/src/lib/plans.json exactly', () {
      final json =
          jsonDecode(File('../backend/src/lib/plans.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(json['trialDays'], kTrialDays);
      expect(json['trialPlan'], kTrialPlan.name);
      final plans = json['plans'] as Map<String, dynamic>;
      // `features`, `description` and `active` are marketing/admin fields the
      // built-in defaults need not mirror.
      expect(plans.keys.toSet(), PlanId.values.map((p) => p.name).toSet());
      final byRank = plans.keys.toList()
        ..sort(
          (a, b) => ((plans[a] as Map)['rank'] as num? ?? 0).compareTo(
            (plans[b] as Map)['rank'] as num? ?? 0,
          ),
        );
      expect(
        PlanId.values.map((p) => p.name).toList(),
        byRank,
        reason: 'same plan order',
      );
      for (final id in PlanId.values) {
        final server = plans[id.name] as Map<String, dynamic>;
        final app = kPlans[id]!;
        if (server['name'] != null) {
          expect(app.name, server['name'], reason: id.name);
        }
        expect(app.priceUsdMonthly, server['priceUsdMonthly'], reason: id.name);
        expect(app.productId, server['productId'], reason: id.name);
        expect(app.priceUsdYearly, server['priceUsdYearly'], reason: id.name);
        expect(app.productIdYearly, server['productIdYearly'], reason: id.name);
        expect(
          app.limits.toJson(),
          Map<String, Object?>.from(server['limits'] as Map),
          reason: '${id.name} limits',
        );
      }
    });

    group('server catalog', () {
      tearDown(resetPlanCatalog);

      test('adopts the prices, limits and product ids the server reports', () {
        final json = {
          'plans': {
            'free': {'name': 'Free', 'rank': 1},
            'pro': {
              'rank': 2,
              'priceUsdMonthly': 4,
              'priceUsdYearly': 40,
              'productId': 'com.studybuddy.studybuddy.pro.monthly.v2',
              'limits': {'aiQuizzesPerMonth': 99, 'maxHardDifficulty': false},
            },
            'max': {'rank': 3, 'priceUsdMonthly': 5},
          },
        };
        final info = SubscriptionInfo.fromJson({
          'plan': 'pro',
          'catalog': json,
        });
        final pro = kPlans[PlanId.pro]!;
        expect(pro.priceUsdMonthly, 4);
        expect(pro.priceUsdYearly, 40);
        expect(pro.productId, 'com.studybuddy.studybuddy.pro.monthly.v2');
        expect(
          pro.productIdYearly,
          'com.studybuddy.studybuddy.pro.yearly',
          reason: 'fields the server leaves out keep their value',
        );
        expect(pro.limits.aiQuizzesPerMonth, 99);
        expect(pro.limits.hardDifficulty, isFalse);
        expect(pro.limits.maxPdfMb, 20, reason: 'untouched limits stay');
        expect(kProductIds, contains('com.studybuddy.studybuddy.pro.monthly.v2'));
        expect(
          info.limits.aiQuizzesPerMonth,
          99,
          reason: 'without its own `limits`, the account gets the catalog values',
        );
        expect(kPlans[PlanId.max]!.priceUsdMonthly, 5);
      });

      test('Free stays free, and junk is ignored', () {
        applyServerCatalog({
          'plans': {
            'free': {
              'priceUsdMonthly': 7,
              'productId': 'x.y.z',
              'limits': {'aiQuizzesPerMonth': 5},
            },
            'max': {'priceUsdMonthly': 'lots', 'productId': 42},
          },
        });
        expect(kPlans[PlanId.free]!.priceUsdMonthly, 0);
        expect(kPlans[PlanId.free]!.productId, isNull);
        expect(kPlans[PlanId.free]!.limits.aiQuizzesPerMonth, 5);
        expect(kPlans[PlanId.max]!.priceUsdMonthly, 5);
        expect(
          kPlans[PlanId.max]!.productId,
          'com.studybuddy.studybuddy.max.monthly',
          reason: 'a wrongly typed value keeps the built-in one',
        );
        applyServerCatalog('nonsense');
        applyServerCatalog(null);
        resetPlanCatalog();
        expect(kPlans[PlanId.max]!.productId, 'com.studybuddy.studybuddy.max.monthly');
      });

      test('replaces the plans: missing ones vanish, a catalog without Free '
          'is ignored, reset restores the defaults', () {
        applyServerCatalog({
          'trialDays': 14,
          'trialPlan': 'gold',
          'plans': {
            'free': {'name': 'Basic'},
            'gold': {
              'name': 'Gold',
              'rank': 2,
              'priceUsdMonthly': 9,
              'features': ['Everything', '  ', 7],
            },
          },
        });
        expect(kPlans.keys.map((p) => p.name), ['free', 'gold']);
        expect(PlanId.free.label, 'Basic');
        expect(kPlans[PlanId.pro], isNull);
        expect(kPlans[PlanId.max], isNull);
        expect(PlanId.parse('gold').label, 'Gold');
        expect(kPlans[PlanId.parse('gold')]!.features, ['Everything']);
        expect(kTrialDays, 14);
        expect(kTrialPlan, PlanId.parse('gold'));
        expect(kProductIds, isEmpty);

        // No usable Free entry: nothing changes.
        applyServerCatalog({
          'plans': {
            'pro': {'priceUsdMonthly': 1},
          },
        });
        expect(kPlans.keys.map((p) => p.name), ['free', 'gold']);

        resetPlanCatalog();
        expect(kPlans.keys.map((p) => p.name), ['free', 'pro', 'max']);
        expect(kTrialDays, 3);
        expect(kTrialPlan, PlanId.pro);
      });

      test('unknown and disabled plans resolve without crashing', () {
        applyServerCatalog({
          'plans': {
            'free': {},
            'pro': {'rank': 2, 'active': false, 'priceUsdMonthly': 3},
            'max': {'rank': 3},
          },
        });
        expect(PlanId.values.map((p) => p.name), ['free', 'max']);
        expect(PlanId.pro.label, 'Starter', reason: 'disabled plans keep their name');
        expect(limitsFor(PlanId.pro).aiQuizzesPerMonth, 60);
        expect(isTopPlan(PlanId.max), isTrue);
        expect(nextPlanAbove(PlanId.pro), PlanId.max);
        expect(nextPlanAbove(PlanId.free), PlanId.max);

        final ghost = PlanId.parse('ghostplan');
        expect(ghost.label, 'Ghostplan');
        expect(ghost.isPaid, isTrue);
        expect(limitsFor(ghost), limitsFor(PlanId.free));
        expect(PlanId.parse(null), PlanId.free);
        expect(PlanId.parse(''), PlanId.free);
        expect(PlanId.parse('pro'), PlanId.pro);
        expect(PlanId.parse('pro').hashCode, PlanId.pro.hashCode);
        final info = SubscriptionInfo.fromJson({
          'plan': 'ghostplan',
          'subscription': {'plan': 'ghostplan', 'pendingPlan': 'other'},
        });
        expect(info.planLabel, 'Ghostplan');
        expect(info.pendingPlan!.label, 'Other');
      });
    });

    test('plans only get more generous going up', () {
      final f = limitsFor(PlanId.free);
      final p = limitsFor(PlanId.pro);
      final m = limitsFor(PlanId.max);
      for (final pair in [(f, p), (p, m)]) {
        expect(pair.$2.aiQuizzesPerMonth, greaterThan(pair.$1.aiQuizzesPerMonth));
        expect(pair.$2.maxQuestionsPerQuiz, greaterThan(pair.$1.maxQuestionsPerQuiz));
        expect(pair.$2.maxFilesPerQuiz, greaterThan(pair.$1.maxFilesPerQuiz));
        expect(pair.$2.maxPdfMb, greaterThan(pair.$1.maxPdfMb));
        expect(pair.$2.maxImageMb, greaterThan(pair.$1.maxImageMb));
        expect(pair.$2.maxContextChars, greaterThan(pair.$1.maxContextChars));
      }
      expect([f.hardDifficulty, f.canRegenerate, f.adFree], everyElement(isFalse));
      expect([p.hardDifficulty, p.canRegenerate, p.adFree], everyElement(isTrue));
      expect(p.priorityAi, isFalse);
      expect(m.priorityAi, isTrue);
    });

    test('product ids map back to plans', () {
      expect(planForProduct(_proId), PlanId.pro);
      expect(planForProduct(_maxId), PlanId.max);
      expect(planForProduct('nope'), isNull);
      expect(planForProduct(_proYearId), PlanId.pro);
      expect(planForProduct(_maxYearId), PlanId.max);
      expect(billingForProduct(_proId), BillingPeriod.monthly);
      expect(billingForProduct(_maxYearId), BillingPeriod.yearly);
      expect(kProductIds, {_proId, _maxId, _proYearId, _maxYearId});
    });

    test('yearly costs less than twelve months', () {
      for (final id in [PlanId.pro, PlanId.max]) {
        final p = kPlans[id]!;
        expect(p.priceUsdYearly, lessThan(p.priceUsdMonthly * 12), reason: id.name);
        expect(p.yearlySavingsPercent, greaterThan(0), reason: id.name);
      }
      expect(kPlans[PlanId.pro]!.priceLabelFor(BillingPeriod.yearly), '\$30');
      expect(kPlans[PlanId.pro]!.yearlyPerMonthLabel, '\$2.50');
      expect(kPlans[PlanId.free]!.yearlySavingsPercent, 0);
    });

    test('upload limits follow the plan and point at the next one', () {
      final free = UploadLimits.forPlan(PlanId.free);
      expect(free.maxFiles, 1);
      expect(free.maxPdfBytes, 5 * 1024 * 1024);
      expect(free.upgradeHint, contains('Starter'));
      expect(UploadLimits.forPlan(PlanId.pro).upgradeHint, contains('Pro'));
      expect(UploadLimits.forPlan(PlanId.max).upgradeHint, isNull);
      expect(UploadLimits.forPlan(PlanId.max).maxFiles, 10);
    });
  });

  group('SubscriptionInfo', () {
    SubscriptionInfo paid({
      required DateTime expires,
      Duration offset = Duration.zero,
      String status = 'active',
    }) => SubscriptionInfo.fromJson({
      'plan': 'pro',
      'status': status,
      'subscription': {
        'plan': 'pro',
        'autoRenew': true,
        'expiresAt': expires.toIso8601String(),
      },
      'serverTime': DateTime.now().toUtc().add(offset).toIso8601String(),
    }, received: DateTime.now());

    test('paid access ends the moment the period ends', () {
      final end = DateTime.utc(2027, 3, 1);
      final info = paid(expires: end);
      expect(info.resolve(end.subtract(const Duration(seconds: 1))).plan, PlanId.pro);
      final after = info.resolve(end.add(const Duration(seconds: 1)));
      expect(after.plan, PlanId.free);
      expect(after.status, SubscriptionStatus.expired);
      expect(after.limits.canRegenerate, isFalse);
    });

    test('a trial that ends reverts to Free without becoming "expired"', () {
      final end = DateTime.utc(2027, 3, 8);
      final info = SubscriptionInfo.fromJson({
        'plan': 'pro',
        'status': 'trial',
        'trial': {'eligible': false, 'endsAt': end.toIso8601String()},
      });
      final after = info.resolve(end.add(const Duration(minutes: 1)));
      expect(after.plan, PlanId.free);
      expect(after.status, SubscriptionStatus.free);
      expect(after.trialUsedUp, isTrue);
    });

    test('a wrong device clock cannot stretch access', () {
      // The device is a week behind the server; the offset corrects for it.
      final server = DateTime.now().toUtc();
      final info = paid(
        expires: server.add(const Duration(days: 1)),
        offset: const Duration(days: 7),
      );
      // Server time is ahead by 7 days, so on the server's clock the period ended.
      expect(info.clockOffset.inDays, 7);
      expect(info.resolve(DateTime.now()).plan, PlanId.free);
    });

    test('grace keeps access, billing retry does not', () {
      expect(SubscriptionStatus.grace.grantsAccess, isTrue);
      expect(SubscriptionStatus.cancelled.grantsAccess, isTrue);
      expect(SubscriptionStatus.billingRetry.grantsAccess, isFalse);
      expect(SubscriptionStatus.expired.grantsAccess, isFalse);
      expect(SubscriptionStatus.revoked.grantsAccess, isFalse);
    });

    test('unknown plan ids and statuses fall back to Free limits', () {
      final info = SubscriptionInfo.fromJson({'plan': 'platinum', 'status': '??'});
      expect(info.plan.label, 'Platinum');
      expect(info.status, SubscriptionStatus.free);
      expect(info.limits.aiQuizzesPerMonth, 3);
    });
  });

  group('free trial (offline demo backend)', () {
    late _Clock clock;
    late SubscriptionController c;

    setUp(() {
      clock = _Clock();
      c = SubscriptionController(
        backend: LocalSubscriptionBackend(clock: clock.call),
        clock: clock.call,
      );
    });
    tearDown(() => c.dispose());

    test('a new user is on Free and offered the trial', () async {
      await c.refresh();
      expect(c.plan, PlanId.free);
      expect(c.canStartTrial, isTrue);
      expect(c.allowsHard, isFalse);
      expect(c.allowsRegenerate, isFalse);
      expect(c.allowsQuestions(10), isTrue);
      expect(c.allowsQuestions(11), isFalse);
    });

    test('starting the trial unlocks Starter for exactly 3 days', () async {
      await c.refresh();
      final r = await c.startTrial();
      expect(r.ok, isTrue);
      expect(c.plan, PlanId.pro);
      expect(c.info.status, SubscriptionStatus.trial);
      expect(c.info.trialStartedAt, clock.now);
      expect(c.info.trialEndsAt, clock.now.add(const Duration(days: 3)));
      expect(c.info.trialDaysLeft(clock.now), 3);
      expect(c.allowsHard, isTrue);
      expect(c.allowsQuestions(20), isTrue);
      expect(c.canStartTrial, isFalse);

      clock.advance(const Duration(days: 1));
      expect(c.info.trialDaysLeft(clock.now), 2);
      expect(c.plan, PlanId.pro);

      clock.advance(const Duration(days: 2, minutes: 1));
      expect(c.plan, PlanId.free, reason: 'trial is over');
      expect(c.allowsHard, isFalse);
      expect(c.trialJustEnded, isTrue, reason: 'time to show the upgrade prompt');
    });

    test('the trial can be used only once', () async {
      await c.refresh();
      await c.startTrial();
      clock.advance(const Duration(days: 8));
      expect(c.canStartTrial, isFalse);
      final again = await c.startTrial();
      expect(again.ok, isFalse);
      expect(again.message, contains('already used'));
      expect(c.plan, PlanId.free);
    });

    test('a trial plan of Free means no trial is offered', () async {
      addTearDown(resetPlanCatalog);
      kTrialPlan = PlanId.free;
      await c.refresh();
      expect(c.canStartTrial, isFalse);
      final r = await c.startTrial();
      expect(r.ok, isFalse);
      expect(c.plan, PlanId.free);
    });

    test('ending the trial early drops back to Free immediately', () async {
      await c.refresh();
      await c.startTrial();
      expect((await c.cancelTrial()).ok, isTrue);
      expect(c.plan, PlanId.free);
      expect(c.canStartTrial, isFalse);
    });

    test('the UI is told when the trial runs out', () async {
      await c.refresh();
      await c.startTrial();
      var notified = 0;
      c.addListener(() => notified++);
      clock.advance(const Duration(days: 8));
      c.refresh(); // the boundary timer would do this in the running app
      await _pump();
      expect(notified, greaterThan(0));
      expect(c.plan, PlanId.free);
    });
  });

  group('plan limits on AI generation', () {
    late _Clock clock;
    late SubscriptionController c;

    setUp(() async {
      clock = _Clock();
      c = SubscriptionController(
        backend: LocalSubscriptionBackend(clock: clock.call),
        clock: clock.call,
      );
      await c.refresh();
    });
    tearDown(() => c.dispose());

    Future<GenerationTicket> reserve({
      int count = 5,
      int difficulty = 2,
      List<UploadSpec> files = const [UploadSpec(isPdf: true, bytes: 1000)],
      bool regenerate = false,
    }) => c.reserveGeneration(
      questionCount: count,
      difficulty: difficulty,
      files: files,
      regenerate: regenerate,
    );

    test('Free: 3 AI quizzes a month, then the allowance is spent', () async {
      for (var i = 0; i < 3; i++) {
        await reserve();
      }
      expect(c.usage.used, 3);
      expect(c.usage.exhausted, isTrue);
      await expectLater(
        reserve(),
        throwsA(
          isA<PlanLimitException>().having((e) => e.quota, 'quota', isTrue),
        ),
      );
    });

    test('a failed generation gives its allowance back', () async {
      final t = await reserve();
      expect(c.usage.used, 1);
      await c.releaseGeneration(t);
      expect(c.usage.used, 0);
    });

    test('Free refuses what the plan does not include', () async {
      await expectLater(reserve(count: 11), throwsA(isA<PlanLimitException>()));
      await expectLater(reserve(difficulty: 3), throwsA(isA<PlanLimitException>()));
      await expectLater(
        reserve(regenerate: true, files: const []),
        throwsA(isA<PlanLimitException>()),
      );
      await expectLater(
        reserve(
          files: const [
            UploadSpec(isPdf: true, bytes: 100),
            UploadSpec(isPdf: false, bytes: 100),
          ],
        ),
        throwsA(isA<PlanLimitException>()),
      );
      await expectLater(
        reserve(files: [UploadSpec(isPdf: true, bytes: 6 * 1024 * 1024)]),
        throwsA(isA<PlanLimitException>()),
      );
      expect(c.usage.used, 0, reason: 'refusals cost nothing');
    });

    test('the trial unlocks the Starter limits', () async {
      await c.startTrial();
      await reserve(
        count: 20,
        difficulty: 3,
        files: [
          for (var i = 0; i < 5; i++) const UploadSpec(isPdf: true, bytes: 15 * 1024 * 1024),
        ],
      );
      await expectLater(reserve(count: 21), throwsA(isA<PlanLimitException>()));
    });

    test('limits come back when the trial ends', () async {
      await c.startTrial();
      clock.advance(const Duration(days: 8));
      await expectLater(reserve(difficulty: 3), throwsA(isA<PlanLimitException>()));
    });
  });

  group('purchases', () {
    late _Clock clock;
    late _FakeServer server;
    late _FakeStore store;
    late SubscriptionController c;
    final opened = <Uri>[];

    setUp(() async {
      clock = _Clock();
      server = _FakeServer(clock)
        ..grants = (jws) => planForProduct(jws.split(':').last);
      store = _FakeStore();
      opened.clear();
      c = SubscriptionController(
        backend: server,
        store: store,
        clock: clock.call,
        openUrl: (u) async {
          opened.add(u);
          return true;
        },
      );
      await c.refresh();
      await c.attach();
      await _pump();
    });
    tearDown(() => c.dispose());

    test('prices come from the App Store in the user’s currency', () {
      expect(c.priceFor(PlanId.pro), '£2.99');
      expect(c.priceFor(PlanId.max), '£4.99');
    });

    test('a purchase unlocks the plan only after the server verifies it', () async {
      store.onBuy = (id) => scheduleMicrotask(() => store.emit(_purchased(id)));
      final r = await c.purchase(PlanId.pro);
      expect(r.ok, isTrue, reason: r.message);
      expect(server.verified, ['JWS:$_proId']);
      expect(c.plan, PlanId.pro);
      expect(c.info.status, SubscriptionStatus.active);
      expect(store.finished, hasLength(1), reason: 'delivered, so Apple stops resending');
      expect(
        store.bought.single,
        '$_proId|11111111-2222-3333-4444-555555555555',
        reason: 'the purchase is tied to this account',
      );
    });

    test('a yearly purchase buys the yearly product and unlocks the same plan', () async {
      store.onBuy = (id) => scheduleMicrotask(() => store.emit(_purchased(id)));
      final r = await c.purchase(PlanId.max, period: BillingPeriod.yearly);
      expect(r.ok, isTrue, reason: r.message);
      expect(store.bought.single.split('|').first, _maxYearId);
      expect(c.plan, PlanId.max);
      expect(c.priceFor(PlanId.max, BillingPeriod.yearly), '£4.99');
    });

    test('a purchase the server rejects does not unlock anything', () async {
      server.verifyError = const ApiException(
        'That purchase could not be verified.',
        status: 400,
        code: 'invalid_receipt',
      );
      store.onBuy = (id) => scheduleMicrotask(() => store.emit(_purchased(id)));
      final r = await c.purchase(PlanId.max);
      expect(r.ok, isFalse);
      expect(r.message, contains('could not be verified'));
      expect(c.plan, PlanId.free);
      expect(store.finished, hasLength(1), reason: 'a permanent rejection is not retried forever');
    });

    test('a network failure keeps the purchase for redelivery', () async {
      server.verifyError = const ApiException(
        'offline',
        network: true,
      );
      store.onBuy = (id) => scheduleMicrotask(() => store.emit(_purchased(id)));
      final r = await c.purchase(PlanId.pro);
      expect(r.ok, isFalse);
      expect(r.message, contains('Restore Purchases'));
      expect(c.plan, PlanId.free);
      expect(store.finished, isEmpty, reason: 'left unfinished so the App Store resends it');
    });

    test('a purchase redelivered later (app was closed) is applied', () async {
      store.emit(_purchased(_proId, 'LATE'));
      await _pump();
      await _pump();
      expect(server.verified, ['LATE:$_proId']);
      expect(c.plan, PlanId.pro);
    });

    test('a purchase that arrives before sign-in waits for the account', () async {
      final lateStore = _FakeStore();
      final fresh = SubscriptionController(
        backend: server,
        store: lateStore,
        clock: clock.call,
      );
      addTearDown(fresh.dispose);
      lateStore.emit(_purchased(_maxId, 'EARLY'));
      await _pump();
      expect(server.verified, isEmpty, reason: 'nobody is signed in yet');
      await fresh.refresh();
      await fresh.attach();
      await _pump();
      await _pump();
      expect(server.verified, ['EARLY:$_maxId']);
      expect(fresh.plan, PlanId.max);
    });

    test('cancelling the Apple sheet changes nothing', () async {
      store.onBuy = (id) => scheduleMicrotask(
        () => store.emit(StoreEvent(kind: StoreEventKind.canceled, productId: id)),
      );
      final r = await c.purchase(PlanId.pro);
      expect(r.canceled, isTrue);
      expect(c.plan, PlanId.free);
      expect(server.verified, isEmpty);
    });

    test('Ask to Buy: waits for approval instead of failing', () async {
      store.onBuy = (id) => scheduleMicrotask(
        () => store.emit(StoreEvent(kind: StoreEventKind.pending, productId: id)),
      );
      final r = await c.purchase(PlanId.pro);
      expect(r.pending, isTrue);
      expect(c.awaitingApproval, isTrue);
      expect(c.plan, PlanId.free);
      // …and once approved, Apple delivers it and the plan unlocks.
      store.emit(_purchased(_proId, 'APPROVED'));
      await _pump();
      await _pump();
      expect(c.plan, PlanId.pro);
      expect(c.awaitingApproval, isFalse);
    });

    test('a store error is reported', () async {
      store.onBuy = (id) => scheduleMicrotask(
        () => store.emit(
          StoreEvent(
            kind: StoreEventKind.failed,
            productId: id,
            message: 'Your payment method was declined.',
          ),
        ),
      );
      final r = await c.purchase(PlanId.pro);
      expect(r.ok, isFalse);
      expect(r.message, 'Your payment method was declined.');
    });

    test('upgrading Starter → Pro switches the plan', () async {
      store.onBuy = (id) => scheduleMicrotask(() => store.emit(_purchased(id)));
      await c.purchase(PlanId.pro);
      expect(c.plan, PlanId.pro);
      await c.purchase(PlanId.max);
      expect(c.plan, PlanId.max);
      expect(c.limits.priorityAi, isTrue);
      expect(c.limits.maxQuestionsPerQuiz, 30);
    });

    test('restore brings back what this Apple ID owns', () async {
      store.entitlements.add('OWNED:$_maxId');
      final r = await c.restore();
      expect(r.ok, isTrue, reason: r.message);
      expect(server.restored.single, ['OWNED:$_maxId']);
      expect(c.plan, PlanId.max);
    });

    test('restore with nothing to restore says so', () async {
      final r = await c.restore();
      expect(r.ok, isFalse);
      expect(r.message, contains('No active subscription'));
      expect(c.plan, PlanId.free);
    });

    test('quiet sync applies a renewal made while the app was closed', () async {
      store.entitlements.add('RENEWED:$_proId');
      final other = SubscriptionController(
        backend: server,
        store: store,
        clock: clock.call,
      );
      addTearDown(other.dispose);
      await other.refresh();
      await other.attach();
      await _pump();
      await _pump();
      expect(other.plan, PlanId.pro);
    });

    test('access ends when the paid period ends (no renewal)', () async {
      store.onBuy = (id) => scheduleMicrotask(() => store.emit(_purchased(id)));
      await c.purchase(PlanId.pro);
      expect(c.allowsHard, isTrue);
      clock.advance(const Duration(days: 30, minutes: 1));
      expect(c.plan, PlanId.free);
      expect(c.allowsHard, isFalse);
      expect(c.info.status, SubscriptionStatus.expired);
    });

    test('Manage opens Apple’s subscription page', () async {
      expect(await c.manage(), isTrue);
      expect(opened.single.host, 'apps.apple.com');
    });

    test('signing out forgets the plan', () async {
      store.onBuy = (id) => scheduleMicrotask(() => store.emit(_purchased(id)));
      await c.purchase(PlanId.pro);
      c.reset();
      expect(c.plan, PlanId.free);
      expect(c.loaded, isFalse);
    });
  });

  group('where purchases are impossible', () {
    test('without an App Store (web/desktop) nothing can be bought', () async {
      final c = SubscriptionController(
        backend: _FakeServer(_Clock()),
        store: _FakeStore()..supported = false,
      );
      addTearDown(c.dispose);
      expect(c.canPurchase, isFalse);
      final r = await c.purchase(PlanId.pro);
      expect(r.ok, isFalse);
      expect(r.message, contains('iPhone'));
      expect((await c.restore()).ok, isFalse);
    });

    test('offline demo accounts cannot buy either', () async {
      final c = SubscriptionController(
        backend: LocalSubscriptionBackend(),
        store: _FakeStore(),
      );
      addTearDown(c.dispose);
      expect(c.canPurchase, isFalse);
      expect((await c.purchase(PlanId.max)).ok, isFalse);
      expect(c.plan, PlanId.free);
    });
  });
}
