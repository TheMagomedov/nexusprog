import 'dart:async';

import 'package:flutter/foundation.dart';

import 'workspace_coordinator.dart';

typedef BrowserWorkspaceCoordinatorFactory =
    Future<NexusBrowserWorkspaceCoordinator> Function(String accountId);

/// Owns exactly one initialized workspace for the active account.
class AccountScopedBrowserWorkspaceHost extends ChangeNotifier {
  AccountScopedBrowserWorkspaceHost({required this.factory});

  final BrowserWorkspaceCoordinatorFactory factory;
  NexusBrowserWorkspaceCoordinator? _coordinator;
  String? _accountId;
  int _generation = 0;
  bool _disposed = false;

  NexusBrowserWorkspaceCoordinator? get coordinator => _coordinator;
  String? get accountId => _accountId;
  bool get isReady => _coordinator != null;

  Future<NexusBrowserWorkspaceCoordinator> activate(String accountId) async {
    if (_disposed) throw StateError('Browser workspace host is disposed.');
    final normalized = accountId.trim();
    if (normalized.isEmpty) throw ArgumentError.value(accountId, 'accountId');
    final current = _coordinator;
    if (_accountId == normalized && current != null) return current;
    final generation = ++_generation;
    _coordinator = null;
    _accountId = normalized;
    notifyListeners();
    if (current != null) {
      await current.prepareForAccountSwitch();
      current.dispose();
    }
    final next = await factory(normalized);
    await next.initialize();
    if (_disposed || generation != _generation) {
      await next.prepareForAccountSwitch();
      next.dispose();
      throw StateError('Browser workspace activation superseded.');
    }
    _coordinator = next;
    notifyListeners();
    return next;
  }

  Future<void> clear() async {
    if (_disposed) return;
    _generation++;
    final current = _coordinator;
    _coordinator = null;
    _accountId = null;
    notifyListeners();
    if (current != null) {
      await current.prepareForAccountSwitch();
      current.dispose();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    final current = _coordinator;
    _coordinator = null;
    _accountId = null;
    if (current != null) {
      unawaited(
        current.prepareForAccountSwitch().whenComplete(current.dispose),
      );
    }
    super.dispose();
  }
}
