enum TwitchNavigationDecision { allow, openInNexusBrowser, oauth, block }

/// Dart mirror of the native WKNavigationDelegate policy. Keeping this pure
/// makes phishing and origin regressions unit-testable without a WebView.
final class TwitchNavigationPolicy {
  const TwitchNavigationPolicy({
    required this.wrapperOrigin,
    this.oauthAllowed = false,
  });

  final Uri wrapperOrigin;
  final bool oauthAllowed;

  TwitchNavigationDecision evaluate(Uri url, {required bool isMainFrame}) {
    if (url.scheme == 'about' && url.toString() == 'about:blank') {
      return TwitchNavigationDecision.allow;
    }
    if (url.scheme != 'https' || url.host.isEmpty || url.userInfo.isNotEmpty) {
      return TwitchNavigationDecision.block;
    }
    if (url.hasPort && url.port != 443) return TwitchNavigationDecision.block;
    final host = url.host.toLowerCase();
    final wrapperMatches =
        host == wrapperOrigin.host.toLowerCase() &&
        url.scheme == wrapperOrigin.scheme &&
        url.port == wrapperOrigin.port;
    if (wrapperMatches) return TwitchNavigationDecision.allow;
    if (_isPlayerOrigin(host)) return TwitchNavigationDecision.allow;
    if (_isOAuthOrigin(host)) {
      return oauthAllowed
          ? TwitchNavigationDecision.oauth
          : TwitchNavigationDecision.openInNexusBrowser;
    }
    return isMainFrame
        ? TwitchNavigationDecision.openInNexusBrowser
        : TwitchNavigationDecision.block;
  }

  bool _isPlayerOrigin(String host) =>
      host == 'twitch.tv' ||
      host.endsWith('.twitch.tv') ||
      host == 'ttvnw.net' ||
      host.endsWith('.ttvnw.net') ||
      host == 'jtvnw.net' ||
      host.endsWith('.jtvnw.net');

  bool _isOAuthOrigin(String host) =>
      host == 'id.twitch.tv' || host == 'passport.twitch.tv';
}
