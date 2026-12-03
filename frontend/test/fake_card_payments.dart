import 'package:studybuddy/core/services/subscription/plan_catalog.dart';
import 'package:studybuddy/core/services/subscription/subscription_backend.dart';
import 'package:studybuddy/core/services/subscription/subscription_models.dart';

/// For fake [SubscriptionBackend]s that only exercise the App Store path:
/// card payments are not part of what they pretend to do.
mixin NoCardPayments {
  Future<CardCheckout> cardCheckout(
    PlanId plan,
    BillingPeriod period, {
    String? returnUrl,
  }) => throw UnimplementedError('card payments are not faked here');

  Future<CardCheckoutResult> cardConfirm(String sessionId) =>
      throw UnimplementedError('card payments are not faked here');

  Future<SubscriptionInfo> cardSetRenewal(bool renew) =>
      throw UnimplementedError('card payments are not faked here');

  Future<Uri> cardPortal({String? returnUrl}) =>
      throw UnimplementedError('card payments are not faked here');
}
