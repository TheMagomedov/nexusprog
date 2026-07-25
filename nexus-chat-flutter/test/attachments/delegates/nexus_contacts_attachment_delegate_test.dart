import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/delegates/nexus_contacts_attachment_delegate.dart';
import 'package:nexus_chat/models/user.dart';

void main() {
  const mapper = NexusUserShareableContactMapper();

  test('maps only the explicit shareable contact fields', () {
    const user = User(
      id: 'user-1',
      email: ' Public@Example.COM ',
      username: 'alice',
      displayName: 'Alice',
      localName: 'Alice Work',
      avatarUrl: 'https://cdn.example.com/avatar.png',
      isOnline: true,
      lastSeen: 'private-last-seen',
      bio: 'private biography',
      status: 'private status',
    );

    final contact = mapper.map(user)!;

    expect(contact.id, 'user-1');
    expect(contact.displayName, 'Alice Work');
    expect(contact.phones, isEmpty);
    expect(contact.emails, const <String>['public@example.com']);
    expect(contact.avatarUrl, 'https://cdn.example.com/avatar.png');
    final wire = contact.toJson().toString();
    expect(wire, isNot(contains('private-last-seen')));
    expect(wire, isNot(contains('private biography')));
    expect(wire, isNot(contains('private status')));
    expect(wire, isNot(contains('alice')));
  });

  test('rejects blocked profiles, invalid email and unsafe avatar URLs', () {
    const blocked = User(
      id: 'blocked',
      email: 'blocked@example.com',
      username: 'blocked',
      displayName: 'Blocked',
      isBlocked: true,
    );
    const missingPublicContactField = User(
      id: 'no-email',
      email: 'not-an-email',
      username: 'handle',
      displayName: 'Handle',
    );
    const unsafeAvatar = User(
      id: 'safe',
      email: 'safe@example.com',
      username: 'safe',
      displayName: 'Safe',
      avatarUrl: 'https://user:password@example.com/avatar#token',
    );

    expect(mapper.map(blocked), isNull);
    expect(mapper.map(missingPublicContactField), isNull);
    expect(mapper.map(unsafeAvatar)?.avatarUrl, isNull);
  });

  test('delegate filters, sorts and de-duplicates contacts', () async {
    final delegate = NexusContactsAttachmentDelegate.withLoader(
      () async => const <User>[
        User(
          id: '2',
          email: 'zoe@example.com',
          username: 'zoe',
          displayName: 'Zoe',
        ),
        User(
          id: '1',
          email: 'alice@example.com',
          username: 'alice.dev',
          displayName: 'Alice',
        ),
        User(
          id: '1',
          email: 'duplicate@example.com',
          username: 'duplicate',
          displayName: 'Duplicate',
        ),
      ],
    );

    final all = await delegate.loadContacts();
    expect(all.map((contact) => contact.displayName), <String>['Alice', 'Zoe']);

    final usernameMatch = await delegate.loadContacts(query: 'ALICE.DEV');
    expect(usernameMatch.map((contact) => contact.id), <String>['1']);

    final emailMatch = await delegate.loadContacts(query: 'zoe@example');
    expect(emailMatch.map((contact) => contact.id), <String>['2']);
  });
}
