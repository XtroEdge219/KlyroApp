import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studybuddy/core/services/subscription/plan_catalog.dart';
import 'package:studybuddy/core/services/subscription/store_gateway.dart';
import 'package:studybuddy/core/services/subscription/subscription_backend.dart';
import 'package:studybuddy/core/services/subscription/subscription_controller.dart';
import 'package:studybuddy/core/services/subscription/subscription_models.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/shared/subscription_screens.dart';

/// A server that takes card payments: the test decides when "Stripe" got paid.
class _CardServer implements SubscriptionBackend {
  _CardServer({this.stripe = true});
  final bool stripe;
  final DateTime now = DateTime.utc(2027, 1, 10, 9);

  PlanId plan = PlanId.free;
  BillingPeriod billing = BillingPeriod.monthly;
  bool autoRenew = true;
  bool paid = false;
  PlanId? checkoutPlan;
  BillingPeriod? checkoutPeriod;
  final List<String> confirmed = [];
  String? lastReturnUrl;

  @override
  bool get canVerifyPurchases => true;

  SubscriptionInfo _view() => SubscriptionInfo.fromJson({
    'plan': plan.name,
    'status': plan.isPaid ? (autoRenew ? 'active' : 'cancelled') : 'free',
    'limits': limitsFor(plan).toJson(),
    'usage': {
      'used': 0,
      'limit': limitsFor(plan).aiQuizzesPerMonth,
      'resetsAt': '2027-02-01T00:00:00Z',
    },
    'subscription': {
      'plan': plan.isPaid ? plan.name : null,
      'provider': plan.isPaid ? 'stripe' : null,
      'billing': plan.isPaid ? billing.name : null,
      'autoRenew': plan.isPaid && autoRenew,
      'expiresAt': plan.isPaid
          ? now.add(const Duration(days: 30)).toIso8601String()
          : null,
    },
    'trial': {'eligible': !plan.isPaid, 'days': 7},
    'payments': {'stripe': stripe},
    'appAccountToken': '11111111-2222-3333-4444-555555555555',
    'serverTime': now.toIso8601String(),
  }, received: now);

  @override
  Future<SubscriptionInfo> fetch() async => _view();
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
    lastReturnUrl = returnUrl;
    if (plan.isPaid) {
      plan = target;
      billing = period;
      return CardCheckout(info: _view());
    }
    checkoutPlan = target;
    checkoutPeriod = period;
    return CardCheckout(
      url: Uri.parse('https://checkout.stripe.test/pay'),
      sessionId: 'cs_test_1',
    );
  }

  @override
  Future<CardCheckoutResult> cardConfirm(String sessionId) async {
    confirmed.add(sessionId);
    if (!paid) return CardCheckoutResult(_view(), 'open');
    plan = checkoutPlan!;
    billing = checkoutPeriod!;
    return CardCheckoutResult(_view(), 'complete');
  }

  @override
  Future<SubscriptionInfo> cardSetRenewal(bool renew) async {
    autoRenew = renew;
    return _view();
  }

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

/// An iPhone: the App Store is the way to pay there.
class _IosStore implements StoreGateway {
  final StreamController<StoreEvent> _events = StreamController.broadcast();
  @override
  bool get isSupported => true;
  @override
  Stream<StoreEvent> get events => _events.stream;
  @override
  void start() {}
  @override
  Future<Map<String, StoreProduct>> loadProducts(Set<String> ids) async =>
      const {};
  @override
  Future<void> buy(String productId, {required String accountToken}) async {}
  @override
  Future<List<String>> restore() async => const [];
  @override
  Future<List<String>> currentEntitlements() async => const [];
  @override
  Future<void> finish(StoreEvent event) async {}
  @override
  void dispose() => _events.close();
}

const _jane = UserProfile(
  name: 'Jane Doe',
  email: 'jane@oxford.edu',
  role: UserRole.student,
  affiliation: 'Undergraduate',
  institution: 'Oxford',
);

Future<void> _tick() => Future<void>.delayed(Duration.zero);

Future<SubscriptionController> _controller(
  _CardServer server, {
  List<Uri>? opened,
  StoreGateway? store,
}) async {
  final c = SubscriptionController(
    backend: server,
    store: store,
    clock: () => server.now,
    openUrl: (u) async {
      opened?.add(u);
      return true;
    },
  );
  await c.refresh();
  await c.attach();
  await _tick();
  return c;
}

Future<void> _pumpPaywall(
  WidgetTester tester,
  SubscriptionController sub,
) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = const Size(390, 4200) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final state = AppState(subscription: sub)..signIn(_jane);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: CupertinoApp(
        debugShowCheckedModeBanner: false,
        theme: appCupertinoTheme,
        home: const PaywallScreen(),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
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

Future<void> _tapDialog(WidgetTester tester, String text) async {
  final f = find.descendant(
    of: find.byType(CupertinoAlertDialog),
    matching: find.text(text),
  );
  expect(f, findsOneWidget, reason: 'dialog button "$text"');
  await tester.tap(f);
  await _settle(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('card payments (controller)', () {
    test('available when the server has Stripe and this is not the iOS app', () async {
      final on = await _controller(_CardServer());
      expect(on.canPayByCard, isTrue);
      expect(on.canPurchase, isTrue);
      final off = await _controller(_CardServer(stripe: false));
      expect(off.canPurchase, isFalse);
      // Inside the iPhone app the App Store is the way to pay.
      final ios = await _controller(_CardServer(), store: _IosStore());
      expect(ios.canPayByCard, isFalse);
      expect(ios.canPurchase, isTrue);
      for (final c in [on, off, ios]) {
        c.dispose();
      }
    });

    test('paying opens Stripe, and the plan unlocks only once it is paid', () async {
      final server = _CardServer();
      final opened = <Uri>[];
      final c = await _controller(server, opened: opened);
      final notices = <ActionResult>[];
      c.checkoutResults.listen(notices.add);

      final r = await c.purchase(PlanId.max, period: BillingPeriod.yearly);
      expect(r.pending, isTrue, reason: r.message);
      expect(opened.single.host, 'checkout.stripe.test');
      expect(server.checkoutPlan, PlanId.max);
      expect(server.checkoutPeriod, BillingPeriod.yearly);
      expect(c.plan, PlanId.free, reason: 'nothing unlocks before payment');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('card_checkout_pending_v1'), startsWith('cs_test_1|'));

      // Back in the app without having paid: still waiting, still remembered.
      await c.confirmCheckout();
      expect(server.confirmed, ['cs_test_1']);
      expect(c.plan, PlanId.free);
      expect(prefs.getString('card_checkout_pending_v1'), isNotNull);
      expect(notices, isEmpty);

      // Paid: the next check unlocks it, tells the user once, and forgets it.
      server.paid = true;
      await c.confirmCheckout();
      await _tick();
      expect(c.plan, PlanId.max);
      expect(c.info.billing, BillingPeriod.yearly);
      expect(c.info.paidByCard, isTrue);
      expect(notices.single.message, contains('Pro'));
      expect(prefs.getString('card_checkout_pending_v1'), isNull);
      await c.confirmCheckout();
      expect(server.confirmed, hasLength(2), reason: 'nothing left to check');
      c.dispose();
    });

    test('a checkout left over from a previous visit is confirmed when signing in', () async {
      SharedPreferences.setMockInitialValues({
        'card_checkout_pending_v1':
            'cs_test_old|${DateTime.utc(2027, 1, 10, 8).millisecondsSinceEpoch}',
      });
      final server = _CardServer()
        ..paid = true
        ..checkoutPlan = PlanId.pro
        ..checkoutPeriod = BillingPeriod.monthly;
      final c = await _controller(server);
      await _tick();
      await _tick();
      expect(server.confirmed, ['cs_test_old']);
      expect(c.plan, PlanId.pro);
      c.dispose();
    });

    test('a card subscriber changes plan on the spot, with no second checkout', () async {
      final server = _CardServer()..plan = PlanId.pro;
      final opened = <Uri>[];
      final c = await _controller(server, opened: opened);
      final r = await c.purchase(PlanId.max);
      expect(r.ok, isTrue, reason: r.message);
      expect(c.plan, PlanId.max);
      expect(opened, isEmpty);
      c.dispose();
    });

    test('cancelling keeps the plan until the period ends, and can be undone', () async {
      final server = _CardServer()..plan = PlanId.pro;
      final c = await _controller(server);
      final off = await c.setCardRenewal(false);
      expect(off.ok, isTrue);
      expect(c.info.status, SubscriptionStatus.cancelled);
      expect(c.plan, PlanId.pro);
      await c.setCardRenewal(true);
      expect(c.info.status, SubscriptionStatus.active);
      c.dispose();
    });

    test('managing a card subscription opens the billing page, not Apple’s', () async {
      final opened = <Uri>[];
      final c = await _controller(_CardServer()..plan = PlanId.pro, opened: opened);
      expect(await c.manage(), isTrue);
      expect(opened.single.host, 'billing.stripe.test');
      c.dispose();
    });
  });

  group('card payments (plans screen)', () {
    testWidgets('Starter and Pro can be bought, and the user is sent to pay', (tester) async {
      final opened = <Uri>[];
      final sub = (await tester.runAsync(() => _controller(_CardServer(), opened: opened)))!;
      await _pumpPaywall(tester, sub);
      expect(find.text('Subscribe on iPhone'), findsNothing);
      expect(find.text('Subscribe to Starter'), findsOneWidget);
      expect(find.text('Subscribe to Pro'), findsOneWidget);
      expect(find.text('Restore purchases'), findsNothing);

      await _tapText(tester, 'Subscribe to Starter');
      expect(opened.single.host, 'checkout.stripe.test');
      expect(find.text('Complete your payment'), findsOneWidget);
      await _tapDialog(tester, 'OK');
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('without card payments set up it stays read-only', (tester) async {
      final sub = (await tester.runAsync(() => _controller(_CardServer(stripe: false))))!;
      await _pumpPaywall(tester, sub);
      expect(find.text('Subscribe on iPhone'), findsNWidgets(2));
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a card subscriber can cancel and resume in the app', (tester) async {
      final server = _CardServer()..plan = PlanId.pro;
      final sub = (await tester.runAsync(() => _controller(server)))!;
      await _pumpPaywall(tester, sub);
      expect(find.text('Manage subscription'), findsOneWidget);
      expect(find.text('Update your card and see invoices'), findsOneWidget);

      await _tapText(tester, 'Cancel subscription');
      expect(find.text('Cancel Starter?'), findsOneWidget);
      await _tapDialog(tester, 'Cancel plan');
      expect(sub.info.status, SubscriptionStatus.cancelled);
      expect(find.text('Resume subscription'), findsOneWidget);
      expect(find.text('Cancel subscription'), findsNothing);

      await _tapText(tester, 'Resume subscription');
      expect(sub.info.status, SubscriptionStatus.active);
      expect(find.text('Cancel subscription'), findsOneWidget);
      sub.dispose();
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
