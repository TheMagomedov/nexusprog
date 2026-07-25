import '../../models/user.dart';
import '../../services/chat_service.dart';
import '../modules/contact_attachment_module.dart';

typedef NexusContactsLoader = Future<List<User>> Function();

/// Converts Nexus contacts into the deliberately small contact-card model.
///
/// Only fields that are already returned as shareable profile/contact data are
/// copied. Presence, biography, status, block state and last-seen information
/// never enter an attachment payload. The mapper also rejects blocked users so
/// a stale contacts response cannot accidentally make them shareable.
final class NexusUserShareableContactMapper {
  const NexusUserShareableContactMapper({
    this.includePublicEmail = true,
    this.includePublicAvatar = true,
  });

  final bool includePublicEmail;
  final bool includePublicAvatar;

  ShareableContact? map(User user) {
    final id = user.id.trim();
    if (id.isEmpty || user.isBlocked || user.blockedMe) return null;

    final displayName = _displayName(user);
    if (displayName.isEmpty) return null;

    final email = includePublicEmail ? _normalizedEmail(user.email) : null;
    final avatar = includePublicAvatar ? _safePublicURL(user.avatarUrl) : null;

    // The current contact-card wire format has phone/email fields only.
    // Nexus profiles do not expose a phone number, and a username must not be
    // mislabeled as one. A profile without an explicitly returned public email
    // is therefore omitted by the delegate rather than leaking another field.
    if (email == null) return null;

    return ShareableContact(
      id: id,
      displayName: displayName,
      emails: <String>[email],
      avatarUrl: avatar,
    );
  }

  String searchText(User user, ShareableContact contact) {
    return <String>[
      contact.displayName,
      user.username,
      ...contact.emails,
    ].join('\n').toLowerCase();
  }

  static String _displayName(User user) {
    final localName = user.localName?.trim() ?? '';
    if (localName.isNotEmpty) return localName;
    final displayName = user.displayName.trim();
    if (displayName.isNotEmpty) return displayName;
    final username = user.username.trim();
    return username.isEmpty ? '' : '@$username';
  }

  static String? _normalizedEmail(String value) {
    final email = value.trim().toLowerCase();
    if (email.isEmpty || email.length > 254) return null;
    final separator = email.indexOf('@');
    if (separator <= 0 || separator == email.length - 1) return null;
    if (email.contains(RegExp(r'[\s\r\n]'))) return null;
    final domain = email.substring(separator + 1);
    if (!domain.contains('.') ||
        domain.startsWith('.') ||
        domain.endsWith('.')) {
      return null;
    }
    return email;
  }

  static String? _safePublicURL(String? value) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasAuthority) return null;
    if (uri.scheme != 'https' && uri.scheme != 'http') return null;
    // Never serialize credentials or URL fragments into a contact card.
    if (uri.userInfo.isNotEmpty || uri.fragment.isNotEmpty) return null;
    return uri.toString();
  }
}

/// Production contact delegate backed by [ChatService.getContacts].
///
/// Loading is injectable to keep the privacy mapping and search behavior
/// deterministic in unit tests without constructing the network client.
final class NexusContactsAttachmentDelegate
    implements ContactAttachmentDelegate {
  NexusContactsAttachmentDelegate(
    ChatService chatService, {
    NexusUserShareableContactMapper mapper =
        const NexusUserShareableContactMapper(),
  }) : this.withLoader(chatService.getContacts, mapper: mapper);

  NexusContactsAttachmentDelegate.withLoader(
    NexusContactsLoader loader, {
    NexusUserShareableContactMapper mapper =
        const NexusUserShareableContactMapper(),
  }) : _loader = loader,
       _mapper = mapper;

  final NexusContactsLoader _loader;
  final NexusUserShareableContactMapper _mapper;

  @override
  Future<List<ShareableContact>> loadContacts({String query = ''}) async {
    final users = await _loader();
    final normalizedQuery = query.trim().toLowerCase();
    final byId = <String, ShareableContact>{};

    for (final user in users) {
      final contact = _mapper.map(user);
      if (contact == null) continue;
      if (normalizedQuery.isNotEmpty &&
          !_mapper.searchText(user, contact).contains(normalizedQuery)) {
        continue;
      }
      byId.putIfAbsent(contact.id, () => contact);
    }

    final contacts = byId.values.toList(growable: false)
      ..sort(
        (left, right) => left.displayName.toLowerCase().compareTo(
          right.displayName.toLowerCase(),
        ),
      );
    return contacts;
  }
}
