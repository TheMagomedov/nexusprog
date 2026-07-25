import 'package:flutter/foundation.dart';

enum NexusQrTargetType { profile, invite, unsupported }

@immutable
class NexusQrTarget {
  const NexusQrTarget._(this.type, this.value);

  const NexusQrTarget.profile(String userId)
    : this._(NexusQrTargetType.profile, userId);

  const NexusQrTarget.invite(String code)
    : this._(NexusQrTargetType.invite, code);

  const NexusQrTarget.unsupported() : this._(NexusQrTargetType.unsupported, '');

  final NexusQrTargetType type;
  final String value;
}

class QrProfileService {
  const QrProfileService._();

  static const String webOrigin = 'https://app.nexus-corp.ru';
  static const String blue = '#102A9F';
  static const String green = '#087D68';
  static const String lightBlue = '#0869D8';
  static const String pink = '#B4155B';
  static const List<String> colorHexValues = [blue, green, lightBlue, pink];

  static String profileWebLink(String userId) =>
      '$webOrigin/user/${Uri.encodeComponent(userId.trim())}';

  static String profileDeepLink(String userId) =>
      'nexus://user/${Uri.encodeComponent(userId.trim())}';

  /// Parses both current Nexus profile links and existing invitation links.
  /// Unknown web hosts are deliberately rejected instead of being interpreted
  /// as raw user identifiers.
  static NexusQrTarget parse(String rawValue) {
    final text = rawValue.trim();
    if (text.isEmpty) return const NexusQrTarget.unsupported();

    final uri = Uri.tryParse(text);
    if (uri == null || !uri.hasScheme) {
      return const NexusQrTarget.unsupported();
    }

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if (scheme == 'nexus') {
      if ((host == 'user' || host == 'profile') &&
          uri.pathSegments.isNotEmpty) {
        return _profile(uri.pathSegments.first);
      }
      if ((host == 'join' || host == 'invite') && uri.pathSegments.isNotEmpty) {
        return _invite(uri.pathSegments.first);
      }
      return const NexusQrTarget.unsupported();
    }

    if (scheme != 'https' || host != 'app.nexus-corp.ru') {
      return const NexusQrTarget.unsupported();
    }
    if (uri.pathSegments.length < 2) {
      return const NexusQrTarget.unsupported();
    }

    final kind = uri.pathSegments.first.toLowerCase();
    if (kind == 'user' || kind == 'profile') {
      return _profile(uri.pathSegments[1]);
    }
    if (kind == 'join' || kind == 'invite') {
      return _invite(uri.pathSegments[1]);
    }
    return const NexusQrTarget.unsupported();
  }

  static NexusQrTarget _profile(String encoded) {
    final id = Uri.decodeComponent(encoded).trim();
    return id.isEmpty
        ? const NexusQrTarget.unsupported()
        : NexusQrTarget.profile(id);
  }

  static NexusQrTarget _invite(String encoded) {
    final code = Uri.decodeComponent(encoded).trim();
    return code.isEmpty
        ? const NexusQrTarget.unsupported()
        : NexusQrTarget.invite(code);
  }
}
