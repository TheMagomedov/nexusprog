// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:html' as html;

bool openExternalUrlForWeb(String url) {
  final safeUrl = url.trim();
  if (safeUrl.isEmpty) return false;

  try {
    final anchor = html.AnchorElement(href: safeUrl)
      ..target = '_blank'
      ..rel = 'noopener noreferrer'
      ..style.display = 'none';
    html.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    return true;
  } catch (_) {
    // Fall through to window.open.
  }

  try {
    final dynamic opened = html.window.open(safeUrl, '_blank');
    try {
      opened?.opener = null;
      opened?.focus();
    } catch (_) {
      // Some browsers return a proxy that cannot be modified or focused.
    }
    return true;
  } catch (_) {
    // Fall through to the same-tab fallback below.
  }

  try {
    html.window.location.assign(safeUrl);
    return true;
  } catch (_) {
    return false;
  }
}
