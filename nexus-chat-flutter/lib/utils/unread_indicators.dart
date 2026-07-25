int totalUnreadCount(Iterable<int> counts) {
  return counts.fold<int>(0, (sum, count) {
    if (count <= 0) return sum;
    return sum + count;
  });
}

String unreadDocumentTitle(int unread, {String baseTitle = 'Nexus Chat'}) {
  final title = baseTitle.trim().isEmpty ? 'Nexus Chat' : baseTitle.trim();
  return unread > 0 ? '($unread) $title' : title;
}
