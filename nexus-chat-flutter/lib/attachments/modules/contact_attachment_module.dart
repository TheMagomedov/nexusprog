import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';
import '../ui/attachment_module_widgets.dart';

@immutable
class ShareableContact {
  const ShareableContact({
    required this.id,
    required this.displayName,
    this.phones = const <String>[],
    this.emails = const <String>[],
    this.avatarUrl,
  });

  final String id;
  final String displayName;
  final List<String> phones;
  final List<String> emails;
  final String? avatarUrl;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'displayName': displayName,
    'phones': phones,
    'emails': emails,
    if (avatarUrl != null) 'avatarUrl': avatarUrl,
  };

  factory ShareableContact.fromJson(Map<String, Object?> json) {
    return ShareableContact(
      id: json['id']?.toString() ?? '',
      displayName: json['displayName']?.toString() ?? '',
      phones: _stringList(json['phones']),
      emails: _stringList(json['emails']),
      avatarUrl: json['avatarUrl']?.toString(),
    );
  }
}

abstract interface class ContactAttachmentDelegate {
  Future<List<ShareableContact>> loadContacts({String query = ''});
}

class EmptyContactAttachmentDelegate implements ContactAttachmentDelegate {
  const EmptyContactAttachmentDelegate();

  @override
  Future<List<ShareableContact>> loadContacts({String query = ''}) async =>
      const <ShareableContact>[];
}

class ContactAttachmentModule extends AttachmentModuleController {
  ContactAttachmentModule({
    required super.dependencies,
    ContactAttachmentDelegate delegate = const EmptyContactAttachmentDelegate(),
  }) : _delegate = delegate,
       searchController = TextEditingController();

  final ContactAttachmentDelegate _delegate;
  final TextEditingController searchController;
  final List<ShareableContact> _contacts = <ShareableContact>[];
  final Map<String, _ContactSelection> _selected =
      <String, _ContactSelection>{};
  Timer? _searchTimer;
  AttachmentError? _error;
  int _loadGeneration = 0;

  @override
  AttachmentCategory get category => AttachmentCategory.contact;

  @override
  String get title => 'Contact';

  @override
  IconData get icon => CupertinoIcons.person_crop_circle;

  List<ShareableContact> get contacts =>
      List<ShareableContact>.unmodifiable(_contacts);
  AttachmentError? get error => _error;

  bool isSelected(String contactId) => _selected.containsKey(contactId);

  bool isPhoneSelected(String contactId, String phone) =>
      _selected[contactId]?.phones.contains(phone) ?? false;

  bool isEmailSelected(String contactId, String email) =>
      _selected[contactId]?.emails.contains(email) ?? false;

  @override
  bool get canSend => _selected.values.any(
    (selection) => selection.phones.isNotEmpty || selection.emails.isNotEmpty,
  );

  @override
  List<PreparedAttachment> get preparedAttachments {
    return _selected.values
        .where(
          (selection) =>
              selection.phones.isNotEmpty || selection.emails.isNotEmpty,
        )
        .map(
          (selection) => PreparedAttachment(
            id: selection.preparedId,
            category: category,
            preview: AttachmentPreview(
              kind: AttachmentPreviewKind.contact,
              title: selection.contact.displayName,
              subtitle:
                  _firstOrNull(selection.phones) ??
                  _firstOrNull(selection.emails),
            ),
            metadata: AttachmentMetadata(<String, Object?>{
              'contactId': selection.contact.id,
              if (selection.contact.avatarUrl != null)
                'avatarUrl': selection.contact.avatarUrl,
            }),
            sendPayload: AttachmentSendPayload(
              type: 'contact',
              data: <String, Object?>{
                'name': selection.contact.displayName,
                'phones': selection.phones.toList(growable: false),
                'emails': selection.emails.toList(growable: false),
              },
            ),
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<void> load() => _loadContacts(searchController.text.trim());

  void updateSearch(String query) {
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 260), () {
      unawaited(_loadContacts(query.trim()));
    });
  }

  Future<void> _loadContacts(String query) async {
    final generation = ++_loadGeneration;
    setLoading(true);
    _error = null;
    try {
      final result = await _delegate.loadContacts(query: query);
      if (isDisposed ||
          generation != _loadGeneration ||
          query != searchController.text.trim()) {
        return;
      }
      _contacts
        ..clear()
        ..addAll(result);
    } catch (error) {
      if (isDisposed || generation != _loadGeneration) return;
      _error = AttachmentError(
        'contacts_failed',
        'Could not load contacts',
        cause: error,
      );
    } finally {
      if (generation == _loadGeneration) setLoading(false);
    }
  }

  @override
  Future<void> suspend() async {
    _searchTimer?.cancel();
    _loadGeneration += 1;
    setLoading(false);
  }

  void toggleContact(ShareableContact contact) {
    if (_selected.remove(contact.id) == null) {
      _selected[contact.id] = _ContactSelection(
        preparedId: dependencies.createId(),
        contact: contact,
        phones: <String>{if (contact.phones.isNotEmpty) contact.phones.first},
        emails: <String>{if (contact.emails.isNotEmpty) contact.emails.first},
      );
    }
    notifyModuleChanged();
  }

  void togglePhone(ShareableContact contact, String phone) {
    final selection = _selected[contact.id];
    if (selection == null) return;
    if (!selection.phones.remove(phone)) selection.phones.add(phone);
    notifyModuleChanged();
  }

  void toggleEmail(ShareableContact contact, String email) {
    final selection = _selected[contact.id];
    if (selection == null) return;
    if (!selection.emails.remove(email)) selection.emails.add(email);
    notifyModuleChanged();
  }

  @override
  Future<void> clearDraft() async {
    _selected.clear();
    searchController.clear();
    notifyModuleChanged();
  }

  @override
  Map<String, Object?> exportDraft() => <String, Object?>{
    if (searchController.text.trim().isNotEmpty)
      'query': searchController.text.trim(),
    if (_selected.isNotEmpty)
      'selected': [
        for (final selection in _selected.values)
          <String, Object?>{
            'preparedId': selection.preparedId,
            'contact': selection.contact.toJson(),
            'phones': selection.phones.toList(),
            'emails': selection.emails.toList(),
          },
      ],
  };

  @override
  Future<void> restoreDraft(Map<String, Object?>? draft) async {
    searchController.text = draft?['query']?.toString() ?? '';
    _selected.clear();
    final rawSelected = draft?['selected'];
    if (rawSelected is List) {
      for (final raw in rawSelected) {
        if (raw is! Map) continue;
        final normalized = raw.map<String, Object?>(
          (key, value) => MapEntry(key.toString(), value),
        );
        final contactMap = normalized['contact'];
        if (contactMap is! Map) continue;
        final contact = ShareableContact.fromJson(
          contactMap.map<String, Object?>(
            (key, value) => MapEntry(key.toString(), value),
          ),
        );
        _selected[contact.id] = _ContactSelection(
          preparedId:
              normalized['preparedId']?.toString() ?? dependencies.createId(),
          contact: contact,
          phones: _stringList(normalized['phones']).toSet(),
          emails: _stringList(normalized['emails']).toSet(),
        );
      }
    }
    notifyModuleChanged();
  }

  @override
  Widget buildView(
    BuildContext context,
    AttachmentModuleViewContext viewContext,
  ) {
    return ContactAttachmentModuleView(module: this, viewContext: viewContext);
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _loadGeneration += 1;
    searchController.dispose();
    super.dispose();
  }
}

class ContactAttachmentModuleView extends StatelessWidget {
  const ContactAttachmentModuleView({
    super.key,
    required this.module,
    required this.viewContext,
  });

  final ContactAttachmentModule module;
  final AttachmentModuleViewContext viewContext;

  @override
  Widget build(BuildContext context) {
    final isRussian = viewContext.isRussian;
    return AnimatedBuilder(
      animation: module,
      builder: (context, _) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: TextField(
                controller: module.searchController,
                onTap: viewContext.onRequestLargeDetent,
                onChanged: (value) {
                  viewContext.onSearchChanged(value.trim().isNotEmpty);
                  module.updateSearch(value);
                },
                style: const TextStyle(color: NexusGlassTokens.primaryText),
                decoration: InputDecoration(
                  hintText: isRussian ? 'Поиск контактов' : 'Search contacts',
                  hintStyle: const TextStyle(
                    color: NexusGlassTokens.secondaryText,
                  ),
                  prefixIcon: const Icon(CupertinoIcons.search),
                  filled: true,
                  fillColor: NexusGlassTokens.groupedSurface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (module.error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  error.message,
                  style: const TextStyle(color: NexusGlassTokens.destructive),
                ),
              ),
            Expanded(
              child: module.isLoading && module.contacts.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : module.contacts.isEmpty
                  ? AttachmentEmptyHint(
                      icon: CupertinoIcons.person_2,
                      title: isRussian ? 'Нет контактов' : 'No contacts',
                      message: isRussian
                          ? 'Передайте системные или Nexus-контакты через ContactAttachmentDelegate.'
                          : 'Supply system or Nexus contacts through ContactAttachmentDelegate.',
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(14, 2, 14, 110),
                      itemCount: module.contacts.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 7),
                      itemBuilder: (context, index) {
                        final contact = module.contacts[index];
                        final selected = module.isSelected(contact.id);
                        final content = Column(
                          children: [
                            AttachmentActionCard(
                              icon: CupertinoIcons.person_crop_circle,
                              title: contact.displayName,
                              subtitle:
                                  _firstOrNull(contact.phones) ??
                                  _firstOrNull(contact.emails),
                              onTap: () => module.toggleContact(contact),
                              emphasized: selected,
                              trailing: Icon(
                                selected
                                    ? CupertinoIcons.checkmark_circle_fill
                                    : CupertinoIcons.circle,
                                color: selected
                                    ? NexusGlassTokens.accent
                                    : NexusGlassTokens.secondaryText,
                              ),
                            ),
                            if (selected)
                              Container(
                                margin: const EdgeInsets.only(top: 3),
                                padding: const EdgeInsets.fromLTRB(10, 2, 4, 4),
                                decoration: BoxDecoration(
                                  color: NexusGlassTokens.groupedSurface,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Column(
                                  children: [
                                    for (final phone in contact.phones)
                                      CheckboxListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(phone),
                                        secondary: const Icon(
                                          CupertinoIcons.phone,
                                          size: 18,
                                        ),
                                        value: module.isPhoneSelected(
                                          contact.id,
                                          phone,
                                        ),
                                        onChanged: (_) =>
                                            module.togglePhone(contact, phone),
                                      ),
                                    for (final email in contact.emails)
                                      CheckboxListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(email),
                                        secondary: const Icon(
                                          CupertinoIcons.mail,
                                          size: 18,
                                        ),
                                        value: module.isEmailSelected(
                                          contact.id,
                                          email,
                                        ),
                                        onChanged: (_) =>
                                            module.toggleEmail(contact, email),
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        );
                        if (!selected || module.preparedAttachments.isEmpty) {
                          return content;
                        }
                        final matches = module.preparedAttachments.where(
                          (attachment) =>
                              attachment.metadata.values['contactId'] ==
                              contact.id,
                        );
                        if (matches.isEmpty) return content;
                        final prepared = matches.first;
                        return AttachmentSourceAnchor(
                          attachmentId: prepared.id,
                          registry: viewContext.sourceGeometryRegistry,
                          child: content,
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _ContactSelection {
  _ContactSelection({
    required this.preparedId,
    required this.contact,
    required this.phones,
    required this.emails,
  });

  final String preparedId;
  final ShareableContact contact;
  final Set<String> phones;
  final Set<String> emails;
}

List<String> _stringList(Object? value) {
  return value is List
      ? value.map((item) => item.toString()).toList(growable: false)
      : const <String>[];
}

String? _firstOrNull(Iterable<String> values) {
  for (final value in values) {
    return value;
  }
  return null;
}
