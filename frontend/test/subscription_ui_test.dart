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

import 'fake_card_payments.dart';

class _Clock {
  DateTime now = DateTime.utc(2027, 1, 10, 9);
  DateTime call() => now;
}

/// A server that grants whatever Apple "signed", like the real one would after
/// checking the signature.
class _Server with NoCardPayments implements SubscriptionBackend {
  _Server(this.clock);
  final _Clock clock;
  PlanId plan = PlanId.free;
  final List<String> verified = [];

  @override
  bool get canVerifyPurchases => true;

  SubscriptionInfo _view() => SubscriptionInfo.fromJson({
    'plan': plan.name,
    'status': plan.isPaid ? 'active' : 'free',
    'limits': limitsFor(plan).toJson(),
    'usage': {
      'used': 0,
      'limit': limitsFor(plan).aiQuizzesPerMonth,
      'resetsAt': '2027-02-01T00:00:00Z',
    },
    'subscription': {
      'plan': plan.isPaid ? plan.name : null,
      'autoRenew': plan.isPaid,
      'expiresAt': plan.isPaid
          ? clock.now.add(const Duration(days: 30)).toIso8601String()
          : null,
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
    plan = signedTransaction.contains('max') ? PlanId.max : PlanId.pro;
    return _view();
  }

  @override
  Future<SubscriptionInfo> restore(List<String> signedTransactions) async {
    if (signedTransactions.isNotEmpty) {
      plan = signedTransactions.first.contains('max') ? PlanId.max : PlanId.pro;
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
  }) async => const GenerationTicket('t');

  @override
  Future<void> release(GenerationTicket ticket) async {}
}

class _Store implements StoreGateway {
  final StreamController<StoreEvent> _events = StreamController.broadcast();
  final List<String> bought = [];
  final List<String> entitlements = [];

  @override
  bool get isSupported => true;
  @override
  Stream<StoreEvent> get events => _events.stream;
  @override
  void start() {}

  @override
  Future<Map<String, StoreProduct>> loadProducts(Set<String> ids) async => {
    for (final id in ids)
      id: StoreProduct(
        id: id,
        title: id,
        price: id.contains('pro') ? '£2.79' : '£4.69',
        currencyCode: 'GBP',
      ),
  };

  @override
  Future<void> buy(String productId, {required String accountToken}) async {
    bought.add(productId);
    scheduleMicrotask(
      () => _events.add(
        StoreEvent(
          kind: StoreEventKind.purchased,
          productId: productId,
          signedTransaction: 'jws:$productId',
        ),
      ),
    );
  }

  @override
  Future<List<String>> restore() async => List.of(entitlements);
  @override
  Future<List<String>> currentEntitlements() async => List.of(entitlements);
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

Future<AppState> _pump(
  WidgetTester tester,
  SubscriptionController sub, {
  Widget home = const PaywallScreen(),
  Size size = const Size(390, 4200),
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = size * 3;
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
  return state;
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

/// Lets the toast timer run out and stops the controller's own timers.
Future<void> _drain(WidgetTester tester, SubscriptionController sub) async {
  sub.dispose();
  await tester.pump(const Duration(seconds: 5));
}

SubscriptionController _local(_Clock clock) {
  final c = SubscriptionController(
    backend: LocalSubscriptionBackend(clock: clock.call),
    clock: clock.call,
  );
  unawaited(c.refresh());
  return c;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TrialEndedPromptHost.suppress = false;
  });

  group('paywall', () {
    testWidgets('shows all three plans, prices and the comparison', (
      tester,
    ) async {
      await _pump(tester, _local(_Clock()));
      expect(find.text('Plans'), findsWidgets);
      expect(find.text('Free'), findsWidgets);
      expect(find.text('Starter'), findsWidgets);
      expect(find.text('Pro'), findsWidgets);
      expect(find.text('\$3'), findsOneWidget);
      expect(find.text('\$5'), findsOneWidget);
      await tester.ensureVisible(find.text('Questions per quiz'));
      expect(find.text('Hard difficulty'), findsWidgets);
      expect(find.text('Priority AI'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an eligible Free user is offered the 3-day trial', (
      tester,
    ) async {
      await _pump(tester, _local(_Clock()));
      expect(find.text('Start 3-day free trial'), findsOneWidget);
      expect(find.text('Current'), findsOneWidget); // Free pill
    });

    testWidgets('starting the trial unlocks Starter and removes the offer', (
      tester,
    ) async {
      final clock = _Clock();
      final sub = _local(clock);
      await _pump(tester, sub);
      await _tapText(tester, 'Start 3-day free trial');
      expect(sub.plan, PlanId.pro);
      expect(sub.info.onTrial, isTrue);
      expect(find.text('Start 3-day free trial'), findsNothing);
      expect(find.text('End free trial'), findsOneWidget);
      expect(find.text('Trial'), findsWidgets);
      await _drain(tester, sub);
    });

    testWidgets('ending the trial returns to Free and it cannot restart', (
      tester,
    ) async {
      final sub = _local(_Clock());
      await _pump(tester, sub);
      await _tapText(tester, 'Start 3-day free trial');
      await _tapText(tester, 'End free trial');
      await _tapDialog(tester, 'End trial');
      expect(sub.plan, PlanId.free);
      expect(find.text('Start 3-day free trial'), findsNothing);
      expect(sub.canStartTrial, isFalse);
      await _drain(tester, sub);
    });

    testWidgets('off iOS the buttons say Subscribe on iPhone and are inert', (
      tester,
    ) async {
      await _pump(tester, _local(_Clock()));
      expect(find.text('Subscribe on iPhone'), findsNWidgets(2));
      await _tapText(tester, 'Restore purchases');
      expect(find.text('Nothing to restore'), findsOneWidget);
      await _tapDialog(tester, 'OK');
    });

    testWidgets('a Starter subscriber sees manage and cancel, not a trial', (
      tester,
    ) async {
      await _pump(tester, SubscriptionController.preview(PlanId.pro));
      expect(find.text('Start 3-day free trial'), findsNothing);
      expect(find.text('Manage subscription'), findsOneWidget);
      expect(find.text('Cancel subscription'), findsOneWidget);
      expect(find.text('Active'), findsWidgets);
    });

    testWidgets('cancelling confirms, then hands off to Apple', (tester) async {
      final opened = <Uri>[];
      final sub = SubscriptionController(
        backend: LocalSubscriptionBackend(preview: PlanId.pro),
        openUrl: (u) async {
          opened.add(u);
          return true;
        },
      );
      unawaited(sub.refresh());
      await _pump(tester, sub);
      await _tapText(tester, 'Cancel subscription');
      expect(find.text('Cancel Starter?'), findsOneWidget);
      await _tapDialog(tester, 'Keep plan');
      expect(opened, isEmpty);

      await _tapText(tester, 'Cancel subscription');
      await _tapDialog(tester, 'Open settings');
      expect(opened, hasLength(1));
      expect(opened.single.host, 'apps.apple.com');
    });

    testWidgets('Pro shows no upgrade path above it', (tester) async {
      await _pump(tester, SubscriptionController.preview(PlanId.max));
      expect(find.text('Current plan'), findsOneWidget);
      expect(find.text('Upgrade to Pro'), findsNothing);
      expect(find.text('Highest limits'), findsNothing);
    });

    testWidgets('buying Starter through the store unlocks it after the server '
        'verifies', (tester) async {
      final clock = _Clock();
      final server = _Server(clock);
      final store = _Store();
      final sub = SubscriptionController(
        backend: server,
        store: store,
        clock: clock.call,
      );
      await sub.attach();
      await _pump(tester, sub);

      expect(find.text('£2.79'), findsOneWidget); // the App Store's own price
      await _tapText(tester, 'Subscribe to Starter');
      expect(store.bought, ['com.studybuddy.studybuddy.pro.monthly']);
      expect(server.verified, hasLength(1));
      expect(sub.plan, PlanId.pro);
      expect(find.text('Current plan'), findsOneWidget);
      expect(find.text('Upgrade to Pro'), findsOneWidget);
      expect(find.text('Cancel subscription'), findsOneWidget);
      await _drain(tester, sub);
    });

    testWidgets(
      'the yearly toggle shows yearly pricing and buys the yearly product',
      (tester) async {
        final clock = _Clock();
        final server = _Server(clock);
        final store = _Store();
        final sub = SubscriptionController(
          backend: server,
          store: store,
          clock: clock.call,
        );
        await sub.attach();
        await _pump(tester, sub);

        expect(find.text('/ month'), findsNWidgets(2));
        expect(find.textContaining('save 17%'), findsNothing);
        expect(find.text('3 AI quizzes a month'), findsOneWidget);
        await _tapText(tester, 'Yearly');
        expect(find.text('/ year'), findsNWidgets(2));
        // Free has no yearly price, so its card only shows under monthly billing.
        expect(find.text('3 AI quizzes a month'), findsNothing);
        expect(find.text('Billed yearly · save 17%'), findsNWidgets(2));

        await _tapText(tester, 'Subscribe to Starter');
        expect(store.bought, ['com.studybuddy.studybuddy.pro.yearly']);
        expect(sub.plan, PlanId.pro);
        await _drain(tester, sub);
      },
    );

    testWidgets('restore brings back a subscription from the Apple ID', (
      tester,
    ) async {
      final clock = _Clock();
      final server = _Server(clock);
      final store = _Store()
        ..entitlements.add('jws:com.studybuddy.studybuddy.max.monthly');
      final sub = SubscriptionController(
        backend: server,
        store: store,
        clock: clock.call,
      );
      await sub.attach();
      await _pump(tester, sub);
      await _tapText(tester, 'Restore purchases');
      expect(sub.plan, PlanId.max);
      expect(find.text('Current plan'), findsOneWidget);
      await _drain(tester, sub);
    });

    testWidgets('narrow phones lay out without overflow', (tester) async {
      await _pump(
        tester,
        SubscriptionController.preview(PlanId.pro),
        size: const Size(320, 700),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('settings row', () {
    testWidgets('shows the plan and opens the paywall', (tester) async {
      await _pump(
        tester,
        SubscriptionController.preview(PlanId.pro),
        home: const CupertinoPageScaffold(
          child: SafeArea(child: SubscriptionSettingsRow()),
        ),
      );
      expect(find.text('Subscription'), findsOneWidget);
      expect(find.text('Starter'), findsOneWidget);
      await _tapText(tester, 'Subscription');
      expect(find.text('Plans'), findsWidgets);
    });
  });

  group('trial-ended prompt', () {
    testWidgets('appears once when the trial lapses, never again', (
      tester,
    ) async {
      final clock = _Clock();
      final sub = _local(clock);
      await sub.startTrial();
      await _pump(
        tester,
        sub,
        home: const TrialEndedPromptHost(
          child: CupertinoPageScaffold(child: Text('home')),
        ),
      );
      expect(find.text('Plans'), findsNothing);

      clock.now = clock.now.add(const Duration(days: 8));
      await sub.refresh();
      await _settle(tester);
      expect(find.text('Plans'), findsWidgets);
      expect(find.textContaining('trial has ended'), findsOneWidget);

      await _tapText(tester, 'Close');
      expect(find.text('Plans'), findsNothing);
      await sub.refresh();
      await _settle(tester);
      expect(find.text('Plans'), findsNothing);
    });

    testWidgets('is silent when the user ended the trial themselves', (
      tester,
    ) async {
      final clock = _Clock();
      final sub = _local(clock);
      await sub.startTrial();
      await _pump(
        tester,
        sub,
        home: const TrialEndedPromptHost(
          child: CupertinoPageScaffold(child: Text('home')),
        ),
      );
      TrialEndedPromptHost.suppress = true;
      await sub.cancelTrial();
      await _settle(tester);
      TrialEndedPromptHost.suppress = false;
      expect(find.text('Plans'), findsNothing);
    });
  });
}
