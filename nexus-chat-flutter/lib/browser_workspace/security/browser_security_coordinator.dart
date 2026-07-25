import 'dart:io';

import 'package:flutter/foundation.dart';

enum BrowserNavigationDecision {
  allow,
  requireConfirmation,
  openExternally,
  block,
}

enum BrowserSecurityReason {
  safe,
  unsafeScheme,
  invalidHost,
  credentialsInUrl,
  dangerousDownload,
  suspectedPhishing,
  protectedContent,
}

@immutable
class BrowserSecurityVerdict {
  const BrowserSecurityVerdict(this.decision, this.reason);

  final BrowserNavigationDecision decision;
  final BrowserSecurityReason reason;
}

abstract interface class SafeBrowsingService {
  Future<bool> isKnownUnsafe(Uri url);
}

class NoopSafeBrowsingService implements SafeBrowsingService {
  const NoopSafeBrowsingService();

  @override
  Future<bool> isKnownUnsafe(Uri url) async => false;
}

/// Shared boundary for web navigation, Quick View and document deep links.
class BrowserSecurityCoordinator {
  BrowserSecurityCoordinator({
    SafeBrowsingService? safeBrowsing,
    this.allowHttp = true,
  }) : safeBrowsing = safeBrowsing ?? const NoopSafeBrowsingService();

  final SafeBrowsingService safeBrowsing;
  final bool allowHttp;

  bool isPublicHttpUrl(Uri url) {
    if (url.scheme != 'https' && !(allowHttp && url.scheme == 'http')) {
      return false;
    }
    if (url.host.isEmpty || url.userInfo.isNotEmpty) return false;
    final host = url.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (_isLocalName(host) || _isForbiddenAddressLiteral(host)) return false;
    return true;
  }

  Future<BrowserSecurityVerdict> evaluateNavigation(Uri url) async {
    if (url.scheme == 'mailto' || url.scheme == 'tel') {
      return const BrowserSecurityVerdict(
        BrowserNavigationDecision.requireConfirmation,
        BrowserSecurityReason.safe,
      );
    }
    if (!isPublicHttpUrl(url)) {
      return BrowserSecurityVerdict(
        BrowserNavigationDecision.block,
        url.userInfo.isNotEmpty
            ? BrowserSecurityReason.credentialsInUrl
            : BrowserSecurityReason.unsafeScheme,
      );
    }
    if (await safeBrowsing.isKnownUnsafe(url)) {
      return const BrowserSecurityVerdict(
        BrowserNavigationDecision.block,
        BrowserSecurityReason.suspectedPhishing,
      );
    }
    return const BrowserSecurityVerdict(
      BrowserNavigationDecision.allow,
      BrowserSecurityReason.safe,
    );
  }

  Uri sanitizeForLogging(Uri url) => Uri(
    scheme: url.scheme,
    host: url.host,
    port: url.hasPort ? url.port : null,
    pathSegments: url.pathSegments,
  );

  bool _isLocalName(String host) {
    if (host == 'localhost') return true;
    return const <String>[
      '.localhost',
      '.local',
      '.internal',
      '.lan',
      '.home',
    ].any(host.endsWith);
  }

  bool _isForbiddenAddressLiteral(String host) {
    final looksLikeAddress =
        host.contains(':') || RegExp(r'^[0-9.]+$').hasMatch(host);
    if (!looksLikeAddress) return false;
    final address = InternetAddress.tryParse(host);
    // Address-shaped but non-canonical/invalid hosts fail closed instead of
    // being handed to DNS where platform-specific numeric parsing can differ.
    if (address == null) return true;
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      final first = bytes[0];
      final second = bytes[1];
      return first == 0 ||
          first == 10 ||
          first == 127 ||
          first >= 224 ||
          (first == 100 && second >= 64 && second <= 127) ||
          (first == 169 && second == 254) ||
          (first == 172 && second >= 16 && second <= 31) ||
          (first == 192 && second == 168);
    }
    if (bytes.every((value) => value == 0)) return true; // ::
    if (bytes.take(15).every((value) => value == 0) && bytes[15] == 1) {
      return true; // ::1
    }
    if ((bytes[0] & 0xFE) == 0xFC || // fc00::/7 unique-local
        (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80) || // fe80::/10
        bytes[0] == 0xFF) {
      return true;
    }
    // IPv4-mapped IPv6 literals must inherit the IPv4 policy.
    final mapped =
        bytes.length == 16 &&
        bytes.take(10).every((value) => value == 0) &&
        bytes[10] == 0xFF &&
        bytes[11] == 0xFF;
    if (mapped) {
      final first = bytes[12];
      final second = bytes[13];
      return first == 0 ||
          first == 10 ||
          first == 127 ||
          first >= 224 ||
          (first == 100 && second >= 64 && second <= 127) ||
          (first == 169 && second == 254) ||
          (first == 172 && second >= 16 && second <= 31) ||
          (first == 192 && second == 168);
    }
    return false;
  }
}
