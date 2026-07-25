String safeFileExtensionFromText(String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty) return '';

  var source = text;
  final parsed = Uri.tryParse(text);
  if (_shouldReadAsUriPath(text, parsed)) {
    source = parsed!.path;
  } else if (_looksLikePath(source)) {
    source = source.split('?').first.split('#').first;
  }

  final name = source.split(RegExp(r'[\\/]')).last;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';

  final ext = name.substring(dot + 1).trim().toLowerCase();
  return RegExp(r'^[a-z0-9]{1,12}$').hasMatch(ext) ? ext : '';
}

String safeDownloadFileName(
  String? rawName, {
  String fallbackStem = 'nexus-attachment',
  String fallbackExtension = 'bin',
  int maxLength = 96,
}) {
  final extension = _cleanExtension(fallbackExtension);
  var name = _baseName(rawName);

  if (name.isEmpty || _isOnlyDots(name)) {
    name = fallbackStem.trim().isEmpty ? 'nexus-attachment' : fallbackStem;
  }

  name = name
      .replaceAll(RegExp(r'[\x00-\x1F\\/:*?"<>|]+'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  if (name.isEmpty || _isOnlyDots(name)) {
    name = fallbackStem.trim().isEmpty ? 'nexus-attachment' : fallbackStem;
  }

  name = name.replaceAll(RegExp(r'^\.+'), '').trim();
  if (name.isEmpty) name = fallbackStem.trim().isEmpty ? 'file' : fallbackStem;

  final dot = name.lastIndexOf('.');
  final hasExtension =
      dot > 0 &&
      dot < name.length - 1 &&
      RegExp(r'^[a-zA-Z0-9]{1,12}$').hasMatch(name.substring(dot + 1));
  if (!hasExtension && extension.isNotEmpty) {
    name = '$name.$extension';
  }

  final reservedStem = _stemForReservedNameCheck(name);
  final reserved = _reservedWindowsNames.contains(reservedStem.toUpperCase());
  if (reserved) {
    name = '_$name';
  }

  final effectiveMax = maxLength < 24 ? 24 : maxLength;
  if (name.length <= effectiveMax) return name;

  final lastDot = name.lastIndexOf('.');
  final suffix = lastDot > 0 ? name.substring(lastDot) : '';
  final available = effectiveMax - suffix.length;
  if (available <= 8) return name.substring(0, effectiveMax);
  return '${name.substring(0, available)}$suffix';
}

String _baseName(String? rawName) {
  final text = rawName?.trim();
  if (text == null || text.isEmpty) return '';

  var source = text;
  final parsed = Uri.tryParse(text);
  if (_shouldReadAsUriPath(text, parsed)) {
    try {
      source = Uri.decodeComponent(parsed!.path);
    } catch (_) {
      source = parsed!.path;
    }
  } else if (_looksLikePath(source)) {
    source = source.split('?').first.split('#').first;
  }

  return source.split(RegExp(r'[\\/]')).last.trim();
}

String _cleanExtension(String value) {
  final ext = value.trim().replaceFirst(RegExp(r'^\.+'), '').toLowerCase();
  return RegExp(r'^[a-z0-9]{1,12}$').hasMatch(ext) ? ext : '';
}

bool _isOnlyDots(String value) => RegExp(r'^\.*$').hasMatch(value.trim());

bool _shouldReadAsUriPath(String text, Uri? parsed) {
  if (parsed == null || parsed.path.isEmpty) return false;
  return text.startsWith('/') || text.contains('://');
}

bool _looksLikePath(String text) => text.contains('/') || text.contains('\\');

String _stemForReservedNameCheck(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

const _reservedWindowsNames = {
  'CON',
  'PRN',
  'AUX',
  'NUL',
  'COM1',
  'COM2',
  'COM3',
  'COM4',
  'COM5',
  'COM6',
  'COM7',
  'COM8',
  'COM9',
  'LPT1',
  'LPT2',
  'LPT3',
  'LPT4',
  'LPT5',
  'LPT6',
  'LPT7',
  'LPT8',
  'LPT9',
};
