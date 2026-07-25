import '../models/user.dart';

String normalizeUserSearchInput(String value) {
  var clean = value
      .replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
  clean = _stripUserSearchDecoration(clean);
  clean = _extractSearchTermFromLink(clean);
  clean = _stripUserSearchDecoration(clean);
  if (clean.toLowerCase().startsWith('mailto:')) {
    clean = clean.substring('mailto:'.length).trim();
  }
  clean = _stripLeadingAt(_stripUserSearchDecoration(clean));
  clean = _stripLeadingAt(_stripUserSearchDecoration(clean));
  return clean.toLowerCase();
}

bool isUserSearchReady(String value) =>
    normalizeUserSearchInput(value).length >= 2;

List<User> parseUserSearchResults(
  Object? data, {
  String query = '',
  String? currentUserId,
}) {
  final list = _extractUserList(data);
  if (list.isEmpty) return const [];
  final normalizedQuery = normalizeUserSearchInput(query);
  final ownId = currentUserId?.trim();

  final users = <User>[];
  final seen = <String>{};
  for (final item in list) {
    if (item is! Map) continue;
    final user = User.fromJson(Map<String, dynamic>.from(item));
    if (user.id.isEmpty || user.id == ownId || !seen.add(user.id)) continue;
    users.add(user);
  }
  if (normalizedQuery.isNotEmpty) {
    users.sort((a, b) => _compareUsersForQuery(a, b, normalizedQuery));
  }
  return users;
}

String _extractSearchTermFromLink(String value) {
  if (value.isEmpty) return value;
  final candidate = _looksLikeBareProfileLink(value) ? 'https://$value' : value;
  final uri = Uri.tryParse(candidate);
  if (uri == null || !uri.hasScheme) return value;

  for (final key in const ['username', 'user', 'user_id', 'uid', 'q', 'id']) {
    final candidate = uri.queryParameters[key]?.trim();
    if (candidate != null && candidate.isNotEmpty) return candidate;
  }

  if (uri.scheme == 'nexus' &&
      (uri.host == 'user' || uri.host == 'profile') &&
      uri.pathSegments.isNotEmpty) {
    return Uri.decodeComponent(uri.pathSegments.last);
  }

  final pathTerm = _extractSearchTermFromPathParts(uri.pathSegments);
  if (pathTerm != null) return pathTerm;

  if (uri.fragment.trim().isNotEmpty) {
    final fragment = uri.fragment.split('?').first.split('#').first;
    final fragmentTerm = _extractSearchTermFromPathParts(fragment.split('/'));
    if (fragmentTerm != null) return fragmentTerm;
  }

  final singlePathTerm = _extractSearchTermFromPathParts(
    uri.pathSegments,
    allowSinglePart: _isKnownNexusHost(uri.host),
  );
  if (singlePathTerm != null) return singlePathTerm;
  return value;
}

String? _extractSearchTermFromPathParts(
  Iterable<String> rawParts, {
  bool allowSinglePart = false,
}) {
  final parts = rawParts
      .map((part) => Uri.decodeComponent(part).trim())
      .where((part) => part.isNotEmpty)
      .toList(growable: false);
  if (parts.isEmpty) return null;
  final markerIndex = parts.indexWhere((part) {
    final clean = part.toLowerCase();
    return clean == 'u' ||
        clean == 'user' ||
        clean == 'users' ||
        clean == 'profile' ||
        clean == 'profiles';
  });
  if (markerIndex >= 0 && markerIndex + 1 < parts.length) {
    return parts[markerIndex + 1];
  }
  final last = parts.last;
  if (last.startsWith('@')) return last;
  if (allowSinglePart &&
      parts.length == 1 &&
      !_isReservedProfileSegment(last)) {
    return last;
  }
  return null;
}

bool _looksLikeBareProfileLink(String value) {
  final text = value.trim();
  if (text.contains('://') || text.contains(' ') || !text.contains('/')) {
    return false;
  }
  final host = text.split('/').first.toLowerCase();
  if (!host.contains('.')) return false;
  return RegExp(r'^[a-z0-9.-]+(?::\d{2,5})?$').hasMatch(host);
}

bool _isKnownNexusHost(String host) {
  final clean = host.toLowerCase();
  return clean == 'nexus-corp.ru' ||
      clean.endsWith('.nexus-corp.ru') ||
      clean == 'nexus.chat' ||
      clean.endsWith('.nexus.chat');
}

bool _isReservedProfileSegment(String value) {
  final clean = value.trim().toLowerCase();
  return clean == 'web' ||
      clean == 'api' ||
      clean == 'app' ||
      clean == 'static' ||
      clean == 'media';
}

String _stripUserSearchDecoration(String value) {
  return value
      .trim()
      .replaceAll(
        RegExp(
          r'''^[\s<>"'\u00AB\u00BB\u2039\u203A\u2018\u2019\u201C\u201D\(\[\{]+|[\s<>"'\u00AB\u00BB\u2039\u203A\u2018\u2019\u201C\u201D\.,;:!\?\)\]\}]+$''',
        ),
        '',
      )
      .trim();
}

String _stripLeadingAt(String value) {
  var clean = value.trimLeft();
  while (clean.startsWith('@')) {
    clean = clean.substring(1).trimLeft();
  }
  return clean;
}

List<dynamic> _extractUserList(Object? data) {
  if (data is List) return data;
  if (data is Map) {
    for (final key in const ['users', 'results', 'items', 'data']) {
      final value = data[key];
      if (value is List) return value;
    }
  }
  return const [];
}

int _compareUsersForQuery(User a, User b, String query) {
  final rank = _rankUserForQuery(
    a,
    query,
  ).compareTo(_rankUserForQuery(b, query));
  if (rank != 0) return rank;

  final aName = _primarySortName(a);
  final bName = _primarySortName(b);
  final lengthCompare = aName.length.compareTo(bName.length);
  if (lengthCompare != 0) return lengthCompare;
  return aName.compareTo(bName);
}

int _rankUserForQuery(User user, String query) {
  final username = user.username.trim().toLowerCase();
  final displayName = user.displayName.trim().toLowerCase();
  final email = user.email.trim().toLowerCase();

  if (username == query) return 0;
  if (displayName == query) return 1;
  if (username.startsWith(query)) return 2;
  if (displayName.startsWith(query)) return 3;
  if (email == query) return 4;
  if (email.startsWith(query)) return 5;
  if (username.contains(query)) return 6;
  if (displayName.contains(query)) return 7;
  if (email.contains(query)) return 8;
  return 20;
}

String _primarySortName(User user) {
  final username = user.username.trim().toLowerCase();
  if (username.isNotEmpty) return username;
  final displayName = user.displayName.trim().toLowerCase();
  if (displayName.isNotEmpty) return displayName;
  return user.email.trim().toLowerCase();
}
