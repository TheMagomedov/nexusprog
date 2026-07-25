import 'twitch_models.dart';

abstract interface class TwitchRedirectResolver {
  /// Resolution belongs on a trusted backend. The iOS client must not follow
  /// an arbitrary redirect chain and become an SSRF/open-redirect oracle.
  Future<Uri> resolve(Uri originalUrl);
}

final class TwitchUrlParser {
  const TwitchUrlParser();

  static const Set<String> _directHosts = <String>{
    'twitch.tv',
    'www.twitch.tv',
    'm.twitch.tv',
    'mobile.twitch.tv',
    'clips.twitch.tv',
  };
  static const Set<String> _reservedChannelPaths = <String>{
    'activate',
    'bits',
    'directory',
    'downloads',
    'drops',
    'following',
    'friends',
    'inventory',
    'jobs',
    'login',
    'p',
    'prime',
    'search',
    'settings',
    'signup',
    'store',
    'subscriptions',
    'team',
    'turbo',
    'videos',
    'wallet',
  };
  static final RegExp _channelPattern = RegExp(r'^[A-Za-z0-9_]{1,25}$');
  static final RegExp _videoPattern = RegExp(r'^[0-9]{1,20}$');
  static final RegExp _clipPattern = RegExp(r'^[A-Za-z0-9_-]{1,100}$');

  TwitchContentReference? parse(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    final normalizedInput = trimmed.contains('://')
        ? trimmed
        : 'https://$trimmed';
    final uri = Uri.tryParse(normalizedInput);
    if (uri == null) return null;
    return parseUri(uri, originalUrl: uri);
  }

  TwitchContentReference? parseUri(Uri uri, {Uri? originalUrl}) {
    if (!_isSafeDirectUrl(uri)) return null;
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments
        .where((segment) => segment.trim().isNotEmpty)
        .toList(growable: false);

    if (host == 'clips.twitch.tv') {
      if (segments.length != 1 || !_clipPattern.hasMatch(segments.first)) {
        return null;
      }
      return _clip(segments.first, originalUrl ?? uri);
    }

    if (segments.length == 2 &&
        segments.first.toLowerCase() == 'videos' &&
        _videoPattern.hasMatch(segments[1])) {
      return _video(segments[1], originalUrl ?? uri);
    }

    if (segments.length == 3 &&
        _channelPattern.hasMatch(segments.first) &&
        segments[1].toLowerCase() == 'clip' &&
        _clipPattern.hasMatch(segments[2])) {
      return _clip(segments[2], originalUrl ?? uri);
    }

    if (segments.length != 1 || !_channelPattern.hasMatch(segments.first)) {
      return null;
    }
    final login = segments.first.toLowerCase();
    if (_reservedChannelPaths.contains(login)) return null;
    return TwitchContentReference(
      kind: TwitchContentKind.liveChannel,
      identifier: login,
      canonicalUrl: Uri.https('www.twitch.tv', '/$login'),
      originalUrl: originalUrl ?? uri,
    );
  }

  /// Accepts a final URL resolved by [TwitchRedirectResolver]. Only the final
  /// official Twitch URL becomes playable; the untrusted original is retained
  /// for audit and is never loaded in the player WebView.
  TwitchContentReference? parseResolved({
    required Uri originalUrl,
    required Uri resolvedUrl,
  }) {
    if (!_isSafeRedirectOrigin(originalUrl)) return null;
    return parseUri(resolvedUrl, originalUrl: originalUrl);
  }

  Future<TwitchContentReference?> resolve(
    Uri originalUrl,
    TwitchRedirectResolver resolver,
  ) async {
    if (!_isSafeRedirectOrigin(originalUrl)) return null;
    final resolved = await resolver.resolve(originalUrl);
    return parseResolved(originalUrl: originalUrl, resolvedUrl: resolved);
  }

  bool _isSafeDirectUrl(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') return false;
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return false;
    if (uri.hasPort && uri.port != 443 && uri.port != 80) return false;
    return _directHosts.contains(uri.host.toLowerCase());
  }

  bool _isSafeRedirectOrigin(Uri uri) {
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      return false;
    }
    if (uri.hasPort && uri.port != 443) return false;
    return !_looksLocal(uri.host);
  }

  bool _looksLocal(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'localhost' || normalized.endsWith('.local')) return true;
    final octets = normalized.split('.').map(int.tryParse).toList();
    if (octets.length != 4 || octets.any((value) => value == null)) {
      return false;
    }
    final first = octets[0]!;
    final second = octets[1]!;
    return first == 0 ||
        first == 10 ||
        first == 127 ||
        (first == 169 && second == 254) ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168);
  }

  TwitchContentReference _video(String id, Uri originalUrl) =>
      TwitchContentReference(
        kind: TwitchContentKind.video,
        identifier: id,
        canonicalUrl: Uri.https('www.twitch.tv', '/videos/$id'),
        originalUrl: originalUrl,
      );

  TwitchContentReference _clip(String slug, Uri originalUrl) =>
      TwitchContentReference(
        kind: TwitchContentKind.clip,
        identifier: slug,
        canonicalUrl: Uri.https('clips.twitch.tv', '/$slug'),
        originalUrl: originalUrl,
      );
}
