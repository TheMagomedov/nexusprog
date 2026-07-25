import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_client.dart';

enum SubscriptionPlanKind { plus, businessCreator }

class BillingProduct {
  final String id;
  final String title;
  final SubscriptionPlanKind kind;

  const BillingProduct({
    required this.id,
    required this.title,
    required this.kind,
  });

  factory BillingProduct.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? json['product_id'] ?? json['productId'] ?? '')
        .toString()
        .trim();
    final title = (json['title'] ?? json['name'] ?? json['display_name'] ?? id)
        .toString()
        .trim();
    final normalized = [
      id,
      title,
      json['plan'],
      json['type'],
      json['slug'],
    ].join(' ').toLowerCase();
    final kind =
        normalized.contains('business') ||
            normalized.contains('creator') ||
            normalized.contains('business_creator')
        ? SubscriptionPlanKind.businessCreator
        : SubscriptionPlanKind.plus;
    return BillingProduct(id: id, title: title, kind: kind);
  }
}

class SubscriptionService extends ChangeNotifier {
  SubscriptionService._();

  static final SubscriptionService instance = SubscriptionService._();

  static const subscriptionUrl = String.fromEnvironment(
    'NEXUS_SUBSCRIPTION_URL',
    defaultValue: 'https://app.nexus-corp.ru/web/',
  );

  bool _opening = false;
  List<BillingProduct> _products = const [];
  Object? _lastError;

  bool get opening => _opening;
  List<BillingProduct> get products => _products;
  Object? get lastError => _lastError;

  Future<List<BillingProduct>> loadProducts({bool force = false}) async {
    if (_products.isNotEmpty && !force) return _products;
    try {
      final response = await ApiClient.I.dio.get<dynamic>('/billing/products');
      final data = response.data;
      final rawList = data is List
          ? data
          : data is Map
          ? (data['items'] ?? data['products'] ?? data['data'])
          : null;
      if (response.statusCode == 200 && rawList is List) {
        _products = rawList
            .whereType<Map>()
            .map((item) => BillingProduct.fromJson(Map.from(item)))
            .where((product) => product.id.isNotEmpty)
            .toList(growable: false);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('load billing products failed: $e');
    }
    return _products;
  }

  Future<bool> openPaymentSite({SubscriptionPlanKind? plan}) async {
    if (_opening) return false;
    _opening = true;
    _lastError = null;
    notifyListeners();
    try {
      final checkoutUri = await _createCheckoutUri(plan);
      final uri = checkoutUri ?? Uri.parse(subscriptionUrl);
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) _lastError = 'Could not open subscription page';
      return ok;
    } catch (e) {
      _lastError = e;
      debugPrint('open subscription site failed: $e');
      return false;
    } finally {
      _opening = false;
      notifyListeners();
    }
  }

  Future<Uri?> _createCheckoutUri(SubscriptionPlanKind? plan) async {
    try {
      final products = await loadProducts(force: _products.isEmpty);
      final selected = _selectProduct(products, plan);
      if (selected == null) return null;
      final response = await ApiClient.I.dio.post<dynamic>(
        '/billing/web/checkout',
        data: {'product_id': selected.id},
      );
      final data = response.data;
      if (data is! Map) return null;
      final url =
          (data['url'] ??
                  data['checkout_url'] ??
                  data['checkoutUrl'] ??
                  data['payment_url'] ??
                  data['paymentUrl'])
              ?.toString()
              .trim();
      if (url == null || url.isEmpty) return null;
      return Uri.tryParse(url);
    } catch (e) {
      _lastError = e;
      debugPrint('create web checkout failed: $e');
      return null;
    }
  }

  BillingProduct? _selectProduct(
    List<BillingProduct> products,
    SubscriptionPlanKind? plan,
  ) {
    if (products.isEmpty) return null;
    if (plan == null) return products.first;
    for (final product in products) {
      if (product.kind == plan) return product;
    }
    return products.first;
  }
}
