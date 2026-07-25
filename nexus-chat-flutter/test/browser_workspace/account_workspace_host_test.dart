import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';

import 'test_support.dart';

void main() {
  test('account switch releases runtime and scrubs private tabs', () async {
    final harnesses = <String, WorkspaceHarness>{};
    final host = AccountScopedBrowserWorkspaceHost(
      factory: (accountId) async {
        final harness = WorkspaceHarness();
        harnesses[accountId] = harness;
        return harness.coordinator;
      },
    );
    addTearDown(host.dispose);

    final first = await host.activate('account-a');
    final persistentId = await first.openWeb(
      url: Uri.parse('https://example.com/persistent'),
    );
    final privateId = await first.openWeb(
      url: Uri.parse('https://example.com/private'),
      privateBrowsing: true,
    );
    expect(first.snapshot.tabs, hasLength(2));

    final second = await host.activate('account-b');
    expect(host.accountId, 'account-b');
    expect(host.coordinator, same(second));
    expect(second.snapshot.tabs, isEmpty);
    expect(first.snapshot.fullscreenVisible, isFalse);
    expect(first.snapshot.tabs.map((tab) => tab.id), [persistentId]);
    expect(first.snapshot.tabs.any((tab) => tab.id == privateId), isFalse);

    // The factories and persistence scopes are account-owned, never shared.
    expect(harnesses.keys, containsAll(<String>['account-a', 'account-b']));
    expect(
      harnesses['account-a']!.backend,
      isNot(harnesses['account-b']!.backend),
    );
  });
}
