
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studybuddy/core/services/subscription/plan_catalog.dart';
import 'package:studybuddy/core/services/subscription/subscription_backend.dart';
import 'package:studybuddy/core/services/subscription/subscription_controller.dart';
import 'package:studybuddy/core/services/subscription/subscription_models.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/shared/subscription_screens.dart';

/// A server whose plan catalogue the test can change between responses, like
/// an admin editing plans in the admin panel. It takes card payments.
class _Server implements SubscriptionBackend {
  final DateTime now = DateTime.utc(2027, 1, 10, 9);

  /// What the next `/api/subscription` response carries as `catalog`.
  Map<String, Object?>? catalog;

  /// The plan id the account holds (any string, as on the real server).
  String plan = 'free';
  bool trialEligible = true;
  bool stripe = true;
  int fetches = 0;
  PlanId? checkoutPlan;
  BillingPeriod? checkoutPeriod;

  @override
  bool get canVerifyPurchases => true;

  SubscriptionInfo _view() {
    final paid = plan != 'free';
    final cat = catalog?['plans'];
    final entry = cat is Map ? cat[plan] : null;
    final limits = entry is Map
        ? PlanLimits.fromJson(entry['limits'] as Map<String, Object?>, limitsFor(PlanId.free))
        : limitsFor(PlanId.parse(plan));
    return SubscriptionInfo.fromJson({
      'plan': plan,
      'status': paid ? 'active' : 'free',
      'limits': limits.toJson(),
      'usage': {
        'used': 0,
        'limit': limits.aiQuizzesPerMonth,
        'resetsAt': '2027-02-01T00:00:00Z',
      },
      'subscription': {
        'plan': paid ? plan : null,
        'provider': paid ? 'stripe' : null,
        'billing': paid ? 'monthly' : null,
        'autoRenew': paid,
        'expiresAt': null,
      },
      'trial': {'eligible': trialEligible && !paid},
      'payments': {'stripe': stripe},
      'appAccountToken': '11111111-2222-3333-4444-555555555555',
      'serverTime': now.toIso8601String(),
      'catalog': ?catalog,
    }, received: now);
  }

  @override
  Future<SubscriptionInfo> fetch() async {
    fetches++;
    return _view();
  }

  @override
  Future<SubscriptionInfo> startTrial() async => _view();
  @override
  Future<SubscriptionInfo> cancelTrial() async => _view();
  @override
  Future<SubscriptionInfo> verify(String signedTransaction) async => _view();
  @override
  Future<SubscriptionInfo> restore(List<String> signedTransactions) async =>
      _view();

  @override
  Future<CardCheckout> cardCheckout(
    PlanId target,
    BillingPeriod period, {
    String? returnUrl,
  }) async {
    checkoutPlan = target;
    checkoutPeriod = period;
    return CardCheckout(
      url: Uri.parse('https://checkout.stripe.test/pay'),
      sessionId: 'cs_test_1',
    );
  }

  @override
  Future<CardCheckoutResult> cardConfirm(String sessionId) async =>
      CardCheckoutResult(_view(), 'open');
  @override
  Future<SubscriptionInfo> cardSetRenewal(bool renew) async => _view();
  @override
  Future<Uri> cardPortal({String? returnUrl}) async =>
      Uri.parse('https://billing.stripe.test/portal');

  @override
  Future<GenerationTicket> reserve({
    required int questionCount,
    required int difficulty,
    required List<UploadSpec> files,
    bool regenerate = false,
    bool questionSet = false,
  }) async => const GenerationTicket('t');

  @override
  Future<void> release(GenerationTicket ticket) async {}
}

Map<String, Object?> _limits({
  int quizzes = 3,
  int questions = 10,
  int files = 1,
  int pdf = 5,
  bool hard = false,
  bool regen = false,
  bool adFree = false,
  bool priority = false,
}) => {
  'aiQuizzesPerMonth': quizzes,
  'aiRequestsPerDay': quizzes * 10,
  'maxQuestionsPerQuiz': questions,
  'maxFilesPerQuiz': files,
  'maxPdfMb': pdf,
  'maxImageMb': 3,
  'maxContextChars': 8000,
  'maxHardDifficulty': hard,
  'canRegenerate': regen,
  'maxSavedQuizzes': 5,
  'maxLibraryDocs': 10,
  'adFree': adFree,
  'priorityAi': priority,
};

Map<String, Object?> _free() => {
  'name': 'Free',
  'description': '',
  'features': <String>[],
  'rank': 1,
  'active': true,
  'priceUsdMonthly': 0,
  'priceUsdYearly': 0,
  'productId': null,
  'productIdYearly': null,
  'limits': _limits(),
};

Map<String, Object?> _paid(
  String name,
  int rank,
  int monthly, {
  int yearly = 0,
  String description = '',
  List<String> features = const [],
  bool active = true,
  Map<String, Object?>? limits,
}) => {
  'name': name,
  'description': description,
  'features': features,
  'rank': rank,
  'active': active,
  'priceUsdMonthly': monthly,
  'priceUsdYearly': yearly,
  'productId': 'test.${name.toLowerCase()}.monthly',
  'productIdYearly': yearly > 0 ? 'test.${name.toLowerCase()}.yearly' : null,
  'limits': limits ?? _limits(quizzes: 60, hard: true, regen: true, adFree: true),
};

const _jane = UserProfile(
  name: 'Jane Doe',
  email: 'jane@oxford.edu',
  role: UserRole.student,
  affiliation: 'Undergraduate',
  institution: 'Oxford',
);

Future<SubscriptionController> _controller(
  _Server server, {
  List<Uri>? opened,
}) async {
  final c = SubscriptionController(
    backend: server,
    clock: () => server.now,
    openUrl: (u) async {
      opened?.add(u);
      return true;
    },
  );
  await c.refresh();
  await c.attach();
  await Future<void>.delayed(Duration.zero);
  return c;
}

/// The controller does real async work, so widget tests build it outside the
/// fake-async zone.
Future<SubscriptionController> _ctl(
  WidgetTester tester,
  _Server server, {
  List<Uri>? opened,
}) async =>
    (await tester.runAsync(() => _controller(server, opened: opened)))!;

Future<void> _pump(
  WidgetTester tester,
  SubscriptionController sub, {
  Widget home = const PaywallScreen(),
  double width = 390,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = Size(width, 4800) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final state = AppState(subscription: sub)..signIn(_jane);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: CupertinoApp(
        debugShowCheckedModeBanner: false,
        theme: appCupertinoTheme,
        home: home,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final f = find.text(text);
  expect(f, findsWidgets, reason: 'looking for "$text"');
  await tester.ensureVisible(f.first);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(f.first, warnIfMissed: false);
  await _settle(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TrialEndedPromptHost.suppress = false;
    resetPlanCatalog();
  });
  tearDown(resetPlanCatalog);

  group('a plan the admin adds', () {
    testWidgets('shows up on the paywall when it opens, and can be bought by '
        'card', (tester) async {
      final server = _Server();
      final opened = <Uri>[];
      final sub = await _ctl(tester, server, opened: opened);
      expect(kPlans.keys.map((p) => p.name), ['free', 'pro', 'max']);

      // The admin adds "Gold" after the app already has its plans.
      server.catalog = {
        'trialDays': 7,
        'trialPlan': 'pro',
        'plans': {
          'free': _free(),
          'pro': _paid('Starter', 2, 3, yearly: 30),
          'max': _paid('Pro', 3, 5, yearly: 50),
          'gold': _paid(
            'Gold',
            4,
            9,
            description: 'For finals season',
            features: ['Unlimited gold stars', 'A personal tutor'],
          ),
        },
      };
      await _pump(tester, sub);

      expect(kPlans.keys.map((p) => p.name), ['free', 'pro', 'max', 'gold']);
      expect(find.text('Gold'), findsWidgets);
      expect(find.text('\$9'), findsOneWidget);
      expect(find.text('For finals season'), findsOneWidget);
      expect(find.text('Unlimited gold stars'), findsOneWidget);
      expect(find.text('A personal tutor'), findsOneWidget);
      // Its own bullets replace the generated ones.
      expect(find.text('60 AI quizzes a month'), findsNWidgets(2)); // pro, max

      await _tapText(tester, 'Subscribe to Gold');
      expect(server.checkoutPlan, PlanId.parse('gold'));
      expect(server.checkoutPeriod, BillingPeriod.monthly);
      expect(opened.single.host, 'checkout.stripe.test');
      expect(find.text('Complete your payment'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(CupertinoAlertDialog),
          matching: find.text('OK'),
        ),
      );
      await _settle(tester);

      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a custom plan outranks the old top plan: Pro can be '
        'upgraded', (tester) async {
      final server = _Server()
        ..plan = 'max'
        ..catalog = {
          'plans': {
            'free': _free(),
            'pro': _paid('Starter', 2, 3),
            'max': _paid('Pro', 3, 5),
            'gold': _paid('Gold', 4, 9),
          },
        };
      final sub = await _ctl(tester, server);
      expect(isTopPlan(PlanId.max), isFalse);
      expect(nextPlanAbove(PlanId.max), PlanId.parse('gold'));
      await _pump(tester, sub);
      expect(find.text('Upgrade to Gold'), findsOneWidget);
      expect(find.text('Highest limits'), findsOneWidget);
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('a plan the admin removes or disables', () {
    testWidgets('a catalog without Pro removes the Pro card', (tester) async {
      final server = _Server()
        ..catalog = {
          'plans': {'free': _free(), 'pro': _paid('Starter', 2, 3, yearly: 30)},
        };
      final sub = await _ctl(tester, server);
      await _pump(tester, sub);

      expect(find.text('Pro'), findsNothing);
      expect(find.text('\$5'), findsNothing);
      expect(find.text('Subscribe to Pro'), findsNothing);
      expect(find.text('Subscribe to Starter'), findsOneWidget);
      expect(find.text('Priority AI'), findsOneWidget); // table row only
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a disabled plan is not offered, but its holder still sees '
        'its name', (tester) async {
      final server = _Server()
        ..plan = 'legacy'
        ..catalog = {
          'plans': {
            'free': _free(),
            'legacy': _paid('Legacy Plus', 2, 4, active: false),
            'pro': _paid('Starter', 3, 3),
          },
        };
      final sub = await _ctl(tester, server);
      expect(sub.plan, PlanId.parse('legacy'));
      expect(PlanId.values.map((p) => p.name), ['free', 'pro']);
      expect(PlanId.all.map((p) => p.name), ['free', 'legacy', 'pro']);
      expect(kProductIds, {'test.starter.monthly'});
      expect(sub.limits.aiQuizzesPerMonth, 60);

      await _pump(tester, sub);
      // Named in the "Your plan" card, never as a purchasable card.
      expect(find.text('Legacy Plus'), findsOneWidget);
      expect(find.text('\$4'), findsNothing);
      expect(find.text('Subscribe to Legacy Plus'), findsNothing);
      expect(find.text('Upgrade to Starter'), findsOneWidget);
      expect(tester.takeException(), isNull);
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a plan id this build never heard of does not crash', (
      tester,
    ) async {
      final server = _Server()..plan = 'mystery';
      final sub = await _ctl(tester, server);
      expect(sub.info.planLabel, 'Mystery');
      await _pump(tester, sub);
      expect(find.text('Mystery'), findsOneWidget);
      expect(tester.takeException(), isNull);
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('plan bullets', () {
    PlanInfo plan(Map<String, Object?> limits, {List<String>? features}) =>
        PlanInfo(
          PlanId.parse('x'),
          1,
          'x.monthly',
          PlanLimits.fromJson(limits, kPlans[PlanId.free]!.limits),
          features: features ?? const [],
        );

    test('are generated from the limits when features is empty', () {
      expect(
        planBullets(
          plan(
            _limits(
              quizzes: 1200,
              questions: 25,
              files: 4,
              pdf: 40,
              hard: true,
              regen: true,
              adFree: true,
              priority: true,
            ),
          ),
        ),
        [
          '1,200 AI quizzes a month',
          'Up to 25 questions per quiz',
          '4 files per quiz, PDFs up to 40 MB',
          'Hard difficulty',
          'New questions from the same material',
          'No ads',
          'Priority AI: files are read in parallel',
        ],
      );
      expect(planBullets(plan(_limits())), [
        '3 AI quizzes a month',
        'Up to 10 questions per quiz',
        '1 file per quiz, PDFs up to 5 MB',
      ]);
    });

    test('the admin\'s features win over the generated ones', () {
      expect(planBullets(plan(_limits(), features: ['Only this'])), [
        'Only this',
      ]);
    });

    testWidgets('a card with no features lists the generated bullets', (
      tester,
    ) async {
      final server = _Server()
        ..catalog = {
          'plans': {
            'free': _free(),
            'gold': _paid(
              'Gold',
              2,
              9,
              limits: _limits(quizzes: 77, files: 3, pdf: 30, priority: true),
            ),
          },
        };
      final sub = await _ctl(tester, server);
      await _pump(tester, sub);
      expect(find.text('77 AI quizzes a month'), findsOneWidget);
      expect(find.text('3 files per quiz, PDFs up to 30 MB'), findsOneWidget);
      expect(
        find.text('Priority AI: files are read in parallel'),
        findsOneWidget,
      );
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('trial settings from the server', () {
    testWidgets('trialDays and trialPlan flow into the copy', (tester) async {
      final server = _Server()
        ..catalog = {
          'trialDays': 14,
          'trialPlan': 'gold',
          'plans': {
            'free': _free(),
            'pro': _paid('Starter', 2, 3),
            'gold': _paid('Gold', 3, 9),
          },
        };
      final sub = await _ctl(tester, server);
      expect(kTrialDays, 14);
      expect(kTrialPlan, PlanId.parse('gold'));
      expect(sub.info.trialDays, 14);

      await _pump(tester, sub);
      expect(find.text('Try Gold free for 14 days'), findsOneWidget);
      expect(find.text('Start 14-day free trial'), findsOneWidget);
      expect(find.text('14-day free trial of Gold'), findsOneWidget);
      expect(
        subscriptionSummary(sub.info, sub.now),
        '14-day Gold trial available',
      );
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('the post-sign-up trial offer uses them too', (tester) async {
      final server = _Server()
        ..stripe = false
        ..catalog = {
          'trialDays': 30,
          'trialPlan': 'max',
          'plans': {
            'free': _free(),
            'pro': _paid('Starter', 2, 3),
            'max': _paid('Pro', 3, 5),
          },
        };
      final sub = await _ctl(tester, server);
      await _pump(tester, sub, home: const TrialOfferScreen());
      expect(find.text('Start my 30-day free trial'), findsOneWidget);
      expect(find.text('30 days of Pro'), findsOneWidget);
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('billing toggle and comparison', () {
    testWidgets('the Monthly / Yearly toggle only exists when some plan has a '
        'yearly price', (tester) async {
      final server = _Server()
        ..catalog = {
          'plans': {'free': _free(), 'gold': _paid('Gold', 2, 9)},
        };
      final sub = await _ctl(tester, server);
      await _pump(tester, sub);
      expect(find.text('Yearly'), findsNothing);
      expect(find.text('Monthly'), findsNothing);
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));

      final server2 = _Server()
        ..catalog = {
          'plans': {
            'free': _free(),
            'gold': _paid('Gold', 2, 10, yearly: 80),
          },
        };
      final sub2 = await _ctl(tester, server2);
      await _pump(tester, sub2);
      expect(find.text('Yearly'), findsOneWidget);
      expect(find.text('Save 33%'), findsOneWidget);
      await _tapText(tester, 'Yearly');
      expect(find.text('\$80'), findsOneWidget);
      await _tapText(tester, 'Subscribe to Gold');
      expect(server2.checkoutPeriod, BillingPeriod.yearly);
      sub2.dispose();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('five plans compare on a 360 px phone without overflow', (
      tester,
    ) async {
      final server = _Server()
        ..catalog = {
          'plans': {
            'free': _free(),
            'basic': _paid('Basic', 2, 1),
            'pro': _paid('Starter', 3, 3),
            'gold': _paid('Gold', 4, 9),
            'platinum': _paid(
              'Platinum',
              5,
              20,
              limits: _limits(quizzes: 500, priority: true),
            ),
          },
        };
      final sub = await _ctl(tester, server);
      await _pump(tester, sub, width: 360);
      for (final n in ['Free', 'Basic', 'Starter', 'Gold', 'Platinum']) {
        expect(find.text(n, skipOffstage: false), findsWidgets, reason: n);
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('freshness', () {
    test('refreshIfStale picks up catalog changes after a resume', () async {
      final server = _Server();
      final sub = await _controller(server);
      expect(kPlans.containsKey(PlanId.parse('gold')), isFalse);
      server.catalog = {
        'plans': {'free': _free(), 'gold': _paid('Gold', 2, 9)},
      };
      await sub.refreshIfStale(); // just fetched: too fresh to repeat
      expect(kPlans.containsKey(PlanId.parse('gold')), isFalse);
      await sub.refreshIfStale(maxAge: Duration.zero);
      expect(kPlans.containsKey(PlanId.parse('gold')), isTrue);
      expect(kPlans.containsKey(PlanId.pro), isFalse);
      sub.dispose();
    });

    test('purchasing a plan that was just removed fails politely', () async {
      final server = _Server()
        ..catalog = {
          'plans': {'free': _free(), 'gold': _paid('Gold', 2, 9)},
        };
      final sub = await _controller(server);
      final r = await sub.purchase(PlanId.max);
      expect(r.ok, isFalse);
      expect(r.message, contains('isn’t available'));
      expect(server.checkoutPlan, isNull);
      sub.dispose();
    });
  });
}
