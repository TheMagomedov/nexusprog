import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_entitlements.dart';
import 'account_scope.dart';
import 'api_client.dart';
import 'serialized_write_queue.dart';

class EntitlementsService extends ChangeNotifier {
  EntitlementsService._() {
    AccountScope.I.addListener(_handleAccountChanged);
  }

  static final EntitlementsService instance = EntitlementsService._();
  static const String _cachePrefix = 'entitlements_v1_';

  final SerializedWriteQueue _writes = SerializedWriteQueue();
  final Map<String, Future<UserEntitlements>> _refreshes =
      <String, Future<UserEntitlements>>{};

  UserEntitlements _current = UserEntitlements.free;
  bool _loading = false;
  String _loadedScope = '';

  UserEntitlements get current => _current;
  bool get loading => _loading;

  String _key(String scope) => '$_cachePrefix$scope';

  void _handleAccountChanged() {
    final scope = AccountScope.I.userId.trim();
    _loadedScope = '';
    _current = UserEntitlements.free;
    _loading = false;
    notifyListeners();
    if (scope.isNotEmpty) unawaited(hydrateFromCache(accountId: scope));
  }

  /// Resets only in-memory state. Durable per-account snapshots are retained
  /// so a force-quit launch in airplane mode can still render the right plan.
  void clear() {
    _current = UserEntitlements.free;
    _loading = false;
    _loadedScope = '';
    notifyListeners();
  }

  Future<UserEntitlements> hydrateFromCache({String? accountId}) async {
    final scope = (accountId ?? AccountScope.I.userId).trim();
    if (scope.isEmpty) return _current;
    await _writes.wait(scope);
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(scope));
      if (raw == null || raw.isEmpty) return _current;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return _current;
      final value = UserEntitlements.fromJson(
        decoded.map<String, dynamic>(
          (key, value) => MapEntry(key.toString(), value),
        ),
      );
      if (AccountScope.I.userId.trim() == scope) {
        _current = value;
        _loadedScope = scope;
        notifyListeners();
      }
      return value;
    } catch (e) {
      debugPrint('entitlements cache unavailable: $e');
      return _current;
    }
  }

  Future<UserEntitlements> refresh() {
    final scope = AccountScope.I.userId.trim();
    if (scope.isEmpty) return Future<UserEntitlements>.value(_current);
    final active = _refreshes[scope];
    if (active != null) return active;

    late final Future<UserEntitlements> operation;
    operation = _refreshForScope(scope).whenComplete(() {
      if (identical(_refreshes[scope], operation)) _refreshes.remove(scope);
    });
    _refreshes[scope] = operation;
    return operation;
  }

  Future<UserEntitlements> _refreshForScope(String scope) async {
    if (_loadedScope != scope) {
      await hydrateFromCache(accountId: scope);
    }
    if (AccountScope.I.userId.trim() == scope) {
      _loading = true;
      notifyListeners();
    }
    try {
      final response = await ApiClient.I.dio.get<dynamic>(
        '/users/me/entitlements',
      );
      if (response.statusCode == 200 && response.data is Map) {
        final data = (response.data as Map).map<String, dynamic>(
          (key, value) => MapEntry(key.toString(), value),
        );
        if (data.isEmpty) return _current;
        final value = UserEntitlements.fromJson(data);
        await _writes.run(scope, () async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_key(scope), jsonEncode(value.toJson()));
        });
        if (AccountScope.I.userId.trim() == scope) {
          _current = value;
          _loadedScope = scope;
        }
        return value;
      }
      debugPrint('entitlements unavailable: status=${response.statusCode}');
    } on DioException catch (e) {
      debugPrint('entitlements failed: ${e.type} ${e.message}');
    } catch (e) {
      debugPrint('entitlements failed: $e');
    } finally {
      if (AccountScope.I.userId.trim() == scope) {
        _loading = false;
        notifyListeners();
      }
    }
    return _current;
  }
}
