import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';

/// A product as the App Store describes it (price in the user's currency).
class StoreProduct {
  final String id;
  final String title;

  /// Localised price, e.g. "$2.99". Always show this one: Apple's regional
  /// pricing can differ from the list price.
  final String price;
  final String currencyCode;

  const StoreProduct({
    required this.id,
    required this.title,
    required this.price,
    this.currencyCode = 'USD',
  });
}

enum StoreEventKind { purchased, pending, canceled, failed }

/// Something the store reported about a purchase.
class StoreEvent {
  final StoreEventKind kind;
  final String productId;

  /// StoreKit's signed transaction (JWS); only set for [StoreEventKind.purchased].
  final String? signedTransaction;
  final String? message;

  /// Opaque token handed back to [StoreGateway.finish].
  final Object? handle;

  const StoreEvent({
    required this.kind,
    required this.productId,
    this.signedTransaction,
    this.message,
    this.handle,
  });
}

/// The App Store, as far as the subscription code needs it.
abstract class StoreGateway {
  /// False off iOS (web, desktop, Android): there is no App Store to buy from.
  bool get isSupported;

  /// Purchases and renewals, including ones that finish while the app is closed.
  Stream<StoreEvent> get events;

  /// Starts delivering [events]. Safe to call repeatedly.
  void start();

  Future<Map<String, StoreProduct>> loadProducts(Set<String> ids);

  /// Opens Apple's purchase sheet. [accountToken] (a UUID) ties the purchase to
  /// this StudyBuddy account so the server can reject it for anyone else.
  Future<void> buy(String productId, {required String accountToken});

  /// Asks the App Store to sync, then returns every signed transaction the
  /// device is currently entitled to.
  Future<List<String>> restore();

  /// Signed transactions the device is entitled to right now (no prompt).
  Future<List<String>> currentEntitlements();

  /// Tells the App Store the purchase was delivered, so it is not redelivered.
  Future<void> finish(StoreEvent event);

  void dispose();
}

/// Used wherever there is no App Store: nothing can be bought.
class UnavailableStoreGateway implements StoreGateway {
  const UnavailableStoreGateway();

  @override
  bool get isSupported => false;

  @override
  Stream<StoreEvent> get events => const Stream.empty();

  @override
  void start() {}

  @override
  Future<Map<String, StoreProduct>> loadProducts(Set<String> ids) async => {};

  @override
  Future<void> buy(String productId, {required String accountToken}) =>
      throw UnsupportedError('Purchases are only available in the iOS app.');

  @override
  Future<List<String>> restore() async => const [];

  @override
  Future<List<String>> currentEntitlements() async => const [];

  @override
  Future<void> finish(StoreEvent event) async {}

  @override
  void dispose() {}
}

/// StoreKit 2 through the `in_app_purchase` plugin (iOS only).
class AppleStoreGateway implements StoreGateway {
  AppleStoreGateway();

  static bool get platformSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  final StreamController<StoreEvent> _events = StreamController.broadcast();
  final Map<String, ProductDetails> _details = {};
  StreamSubscription<List<PurchaseDetails>>? _sub;

  InAppPurchase get _iap => InAppPurchase.instance;

  @override
  bool get isSupported => platformSupported;

  @override
  Stream<StoreEvent> get events => _events.stream;

  @override
  void start() {
    if (!isSupported || _sub != null) return;
    _sub = _iap.purchaseStream.listen(
      _onUpdates,
      onError: (Object e) => _events.add(
        StoreEvent(
          kind: StoreEventKind.failed,
          productId: '',
          message: 'The App Store reported an error. Try again.',
        ),
      ),
    );
  }

  void _onUpdates(List<PurchaseDetails> updates) {
    for (final p in updates) {
      switch (p.status) {
        case PurchaseStatus.pending:
          _events.add(
            StoreEvent(kind: StoreEventKind.pending, productId: p.productID),
          );
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          _events.add(
            StoreEvent(
              kind: StoreEventKind.purchased,
              productId: p.productID,
              signedTransaction: p.verificationData.serverVerificationData,
              handle: p,
            ),
          );
        case PurchaseStatus.canceled:
          _events.add(
            StoreEvent(
              kind: StoreEventKind.canceled,
              productId: p.productID,
              handle: p,
            ),
          );
          if (p.pendingCompletePurchase) _iap.completePurchase(p);
        case PurchaseStatus.error:
          _events.add(
            StoreEvent(
              kind: StoreEventKind.failed,
              productId: p.productID,
              message:
                  p.error?.message ?? 'The purchase could not be completed.',
              handle: p,
            ),
          );
          if (p.pendingCompletePurchase) _iap.completePurchase(p);
      }
    }
  }

  @override
  Future<Map<String, StoreProduct>> loadProducts(Set<String> ids) async {
    if (!isSupported) return {};
    if (!await _iap.isAvailable()) return {};
    final res = await _iap.queryProductDetails(ids);
    for (final d in res.productDetails) {
      _details[d.id] = d;
    }
    return {
      for (final d in res.productDetails)
        d.id: StoreProduct(
          id: d.id,
          title: d.title,
          price: d.price,
          currencyCode: d.currencyCode,
        ),
    };
  }

  @override
  Future<void> buy(String productId, {required String accountToken}) async {
    final details = _details[productId];
    if (details == null) {
      throw StateError(
        'This plan is not available in the App Store right now.',
      );
    }
    await _iap.buyNonConsumable(
      purchaseParam: PurchaseParam(
        productDetails: details,
        applicationUserName: accountToken,
      ),
    );
  }

  @override
  Future<List<String>> currentEntitlements() async {
    if (!isSupported) return const [];
    final txns = await SK2Transaction.currentEntitlements();
    return [
      for (final t in txns)
        if (t.receiptData != null && t.receiptData!.isNotEmpty) t.receiptData!,
    ];
  }

  @override
  Future<List<String>> restore() async {
    if (!isSupported) return const [];
    await _iap.restorePurchases();
    return currentEntitlements();
  }

  @override
  Future<void> finish(StoreEvent event) async {
    final h = event.handle;
    if (h is PurchaseDetails && h.pendingCompletePurchase) {
      await _iap.completePurchase(h);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _sub = null;
    _events.close();
  }
}
