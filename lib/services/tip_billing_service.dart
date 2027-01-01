import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

enum TipBillingStatus { idle, loading, ready, purchasing, unavailable, error }

/// Handles optional, consumable "Support Development" tips via Google Play
/// Billing (no features or content are unlocked by tipping).
///
/// Configure matching **consumable** one-time in-app products in Google Play
/// Console using the IDs in [tipProductIds].
class TipBillingService extends ChangeNotifier {
  static const String tipSmallId = 'chehak_tip_small';
  static const String tipMediumId = 'chehak_tip_medium';
  static const String tipLargeId = 'chehak_tip_large';

  static const Set<String> tipProductIds = {
    tipSmallId,
    tipMediumId,
    tipLargeId,
  };

  final InAppPurchase _iap;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;

  TipBillingStatus _status = TipBillingStatus.idle;
  List<ProductDetails> _products = const [];
  String? _activeProductId;
  String? _errorMessage;
  String? _thankYouProductTitle;
  int _thankYouSeq = 0;
  bool _disposed = false;

  TipBillingService({InAppPurchase? iap}) : _iap = iap ?? InAppPurchase.instance;

  TipBillingStatus get status => _status;
  List<ProductDetails> get products => _products;
  String? get activeProductId => _activeProductId;
  String? get errorMessage => _errorMessage;
  String? get thankYouProductTitle => _thankYouProductTitle;
  int get thankYouSeq => _thankYouSeq;

  /// Connects to the store stream and loads localized consumable tip products.
  Future<void> loadProducts() async {
    _ensureSubscribed();
    _status = TipBillingStatus.loading;
    _errorMessage = null;
    _notify();

    try {
      final available = await _iap.isAvailable();
      if (!available) {
        _status = TipBillingStatus.unavailable;
        _products = const [];
        _errorMessage =
            'Google Play Billing is unavailable on this device right now.';
        _notify();
        return;
      }

      final response = await _iap.queryProductDetails(tipProductIds);
      if (response.error != null) {
        _status = TipBillingStatus.error;
        _products = const [];
        _errorMessage =
            response.error!.message.isNotEmpty
                ? response.error!.message
                : 'Could not load coffee options from Google Play.';
        _notify();
        return;
      }

      final sorted = List<ProductDetails>.from(response.productDetails)
        ..sort((a, b) => a.rawPrice.compareTo(b.rawPrice));
      _products = sorted;

      if (sorted.isEmpty) {
        _status = TipBillingStatus.unavailable;
        _errorMessage =
            'Coffee options are not yet available in Google Play for this build.';
      } else {
        _status = TipBillingStatus.ready;
      }
      _notify();
    } catch (_) {
      _status = TipBillingStatus.error;
      _products = const [];
      _errorMessage = 'Could not connect to Google Play. Please try again.';
      _notify();
    }
  }

  /// Launches Google Play's native billing sheet for a consumable tip.
  Future<void> buyTip(ProductDetails product) async {
    if (_status == TipBillingStatus.purchasing) return;
    _ensureSubscribed();
    _status = TipBillingStatus.purchasing;
    _activeProductId = product.id;
    _errorMessage = null;
    _notify();

    try {
      final param = PurchaseParam(productDetails: product);
      final started = await _iap.buyConsumable(
        purchaseParam: param,
        autoConsume: true,
      );
      if (!started) {
        _status = _products.isEmpty
            ? TipBillingStatus.unavailable
            : TipBillingStatus.ready;
        _activeProductId = null;
        _errorMessage = 'Could not start the Google Play checkout flow.';
        _notify();
      }
    } catch (_) {
      _status = _products.isEmpty
          ? TipBillingStatus.unavailable
          : TipBillingStatus.ready;
      _activeProductId = null;
      _errorMessage = 'Unable to start purchase. Please try again.';
      _notify();
    }
  }

  void clearMessage() {
    _errorMessage = null;
    _notify();
  }

  void clearThankYou() {
    _thankYouProductTitle = null;
    _notify();
  }

  void _ensureSubscribed() {
    _purchaseSub ??= _iap.purchaseStream.listen(
      _onPurchaseUpdates,
      onError: (_) {
        _status = _products.isEmpty
            ? TipBillingStatus.error
            : TipBillingStatus.ready;
        _activeProductId = null;
        _errorMessage = 'Something went wrong with Google Play Billing.';
        _notify();
      },
    );
  }

  Future<void> _onPurchaseUpdates(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (!tipProductIds.contains(purchase.productID)) continue;

      switch (purchase.status) {
        case PurchaseStatus.pending:
          _status = TipBillingStatus.purchasing;
          _activeProductId = purchase.productID;
          _errorMessage = null;
          _notify();
          break;

        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          // Tips are strictly consumable — always complete/consume promptly
          // and never unlock features or store entitlements.
          if (purchase.pendingCompletePurchase) {
            try {
              await _iap.completePurchase(purchase);
            } catch (_) {}
          }
          final title = _cleanTitleForId(purchase.productID);
          _activeProductId = null;
          _errorMessage = null;
          _status = _products.isEmpty
              ? TipBillingStatus.idle
              : TipBillingStatus.ready;
          if (purchase.status == PurchaseStatus.purchased) {
            _thankYouProductTitle = title;
            _thankYouSeq++;
          }
          _notify();
          break;

        case PurchaseStatus.canceled:
          if (purchase.pendingCompletePurchase) {
            try {
              await _iap.completePurchase(purchase);
            } catch (_) {}
          }
          _activeProductId = null;
          _status = _products.isEmpty
              ? TipBillingStatus.unavailable
              : TipBillingStatus.ready;
          _notify();
          break;

        case PurchaseStatus.error:
          if (purchase.pendingCompletePurchase) {
            try {
              await _iap.completePurchase(purchase);
            } catch (_) {}
          }
          _activeProductId = null;
          _status = _products.isEmpty
              ? TipBillingStatus.error
              : TipBillingStatus.ready;
          _errorMessage =
              purchase.error?.message.isNotEmpty == true
                  ? purchase.error!.message
                  : 'The purchase could not be completed.';
          _notify();
          break;
      }
    }
  }

  String _cleanTitleForId(String productId) {
    for (final p in _products) {
      if (p.id == productId) {
        return cleanProductTitle(p.title);
      }
    }
    return switch (productId) {
      tipSmallId => 'Small Coffee',
      tipMediumId => 'Medium Coffee',
      tipLargeId => 'Large Coffee',
      _ => 'Coffee',
    };
  }

  /// Removes the trailing ` (App Name)` suffix Google Play appends to titles.
  static String cleanProductTitle(String rawTitle) {
    final trimmed = rawTitle.trim();
    final idx = trimmed.lastIndexOf('(');
    if (idx > 0 && trimmed.endsWith(')')) {
      return trimmed.substring(0, idx).trim();
    }
    return trimmed;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _purchaseSub?.cancel();
    super.dispose();
  }
}
