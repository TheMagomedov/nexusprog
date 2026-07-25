import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'web_url_launcher_stub.dart'
    if (dart.library.html) 'web_url_launcher_html.dart';

final RegExp _messageUrlPattern = RegExp(
  r'(?:(?:https?:\/\/|nexus:\/\/|www\.)[^\s<>\[\]{}"]+|(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:[a-z]{2,63})(?::\d{2,5})?(?:[\/?#][^\s<>\[\]{}"]*)?)',
  caseSensitive: false,
);

List<String> extractClickableMessageUrls(String text) {
  final urls = <String>[];
  for (final match in _messageUrlPattern.allMatches(text)) {
    if (_isEmailHostMatch(text, match)) continue;
    final raw = match.group(0) ?? '';
    final clean = _stripTrailingPunctuation(raw);
    if (clean.isNotEmpty) urls.add(clean);
  }
  return urls;
}

String? normalizeClickableMessageUrl(String raw) {
  final value = _stripTrailingPunctuation(raw.trim());
  if (value.isEmpty) return null;
  final parsedRaw = Uri.tryParse(value);
  final normalized = parsedRaw == null || parsedRaw.scheme.isEmpty
      ? 'https://$value'
      : value;
  final uri = Uri.tryParse(normalized);
  if (uri == null ||
      (uri.scheme != 'http' &&
          uri.scheme != 'https' &&
          uri.scheme != 'nexus')) {
    return null;
  }
  if ((uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isEmpty) {
    return null;
  }
  return uri.toString();
}

Future<bool> openClickableMessageUrl(String raw) async {
  final normalized = normalizeClickableMessageUrl(raw);
  if (normalized == null) return false;
  final uri = Uri.parse(normalized);
  try {
    if (kIsWeb && openExternalUrlForWeb(normalized)) {
      return true;
    }
    final mode = kIsWeb
        ? LaunchMode.platformDefault
        : LaunchMode.externalApplication;
    final launched = await launchUrl(
      uri,
      mode: mode,
      webOnlyWindowName: kIsWeb ? '_blank' : null,
    );
    if (!launched && mode != LaunchMode.platformDefault) {
      return launchUrl(uri, mode: LaunchMode.platformDefault);
    }
    return launched;
  } catch (e) {
    debugPrint('Could not open link $uri: $e');
    return false;
  }
}

typedef ClickableMessageUrlHandler = FutureOr<bool> Function(Uri url);

bool _isEmailHostMatch(String text, RegExpMatch match) {
  return match.start > 0 && text[match.start - 1] == '@';
}

String _stripTrailingPunctuation(String value) {
  var end = value.length;
  while (end > 0 && _isTrailingUrlPunctuation(value.substring(0, end))) {
    end--;
  }
  return value.substring(0, end);
}

bool _isTrailingUrlPunctuation(String value) {
  if (value.isEmpty) return false;
  final last = value[value.length - 1];
  if (".,!?;:'\"»›”’".contains(last)) return true;
  if (last == ')' && _countChar(value, '(') < _countChar(value, ')')) {
    return true;
  }
  if (last == ']' && _countChar(value, '[') < _countChar(value, ']')) {
    return true;
  }
  return false;
}

int _countChar(String value, String char) {
  var count = 0;
  for (var i = 0; i < value.length; i++) {
    if (value[i] == char) count++;
  }
  return count;
}

class ClickableMessageText extends StatefulWidget {
  const ClickableMessageText(
    this.text, {
    super.key,
    this.style,
    this.linkStyle,
    this.selectable = false,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.textAlign = TextAlign.start,
    this.softWrap = true,
    this.onOpenUrl,
  });

  final String text;
  final TextStyle? style;
  final TextStyle? linkStyle;
  final bool selectable;
  final int? maxLines;
  final TextOverflow overflow;
  final TextAlign textAlign;
  final bool softWrap;
  final ClickableMessageUrlHandler? onOpenUrl;

  @override
  State<ClickableMessageText> createState() => _ClickableMessageTextState();
}

class _ClickableMessageTextState extends State<ClickableMessageText> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    final baseStyle = widget.style ?? DefaultTextStyle.of(context).style;
    final linkStyle =
        widget.linkStyle ??
        baseStyle.copyWith(
          color: widget.style?.color ?? Theme.of(context).colorScheme.primary,
          decoration: TextDecoration.underline,
          decorationColor:
              widget.style?.color ?? Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
        );
    final clickableUrls = extractClickableMessageUrls(widget.text);
    final hasClickableUrl = clickableUrls.isNotEmpty;
    final root = TextSpan(
      style: baseStyle,
      children: _buildSpans(widget.text, linkStyle),
    );
    if (widget.selectable && !hasClickableUrl) {
      return SelectableText.rich(
        root,
        maxLines: widget.maxLines,
        textAlign: widget.textAlign,
      );
    }
    final richText = RichText(
      text: root,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textAlign: widget.textAlign,
      softWrap: widget.softWrap,
    );
    return richText;
  }

  List<InlineSpan> _buildSpans(String text, TextStyle linkStyle) {
    _disposeRecognizers();
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _messageUrlPattern.allMatches(text)) {
      if (_isEmailHostMatch(text, match)) continue;
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final raw = match.group(0) ?? '';
      final clean = _stripTrailingPunctuation(raw);
      final trailing = raw.substring(clean.length);
      if (clean.isNotEmpty) {
        final recognizer = TapGestureRecognizer()
          ..onTap = () => _openUrl(clean);
        _recognizers.add(recognizer);
        spans.add(
          TextSpan(
            text: clean,
            style: linkStyle,
            recognizer: recognizer,
            mouseCursor: SystemMouseCursors.click,
          ),
        );
      }
      if (trailing.isNotEmpty) {
        spans.add(TextSpan(text: trailing));
      }
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return spans;
  }

  Future<void> _openUrl(String raw) async {
    final normalized = normalizeClickableMessageUrl(raw);
    if (normalized == null) {
      await _showOpenFailure(normalized: null);
      return;
    }
    final uri = Uri.parse(normalized);
    var opened = false;
    final handler = widget.onOpenUrl;
    if (handler != null) {
      try {
        opened = await handler(uri);
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'nexus clickable message text',
            context: ErrorDescription('while opening $uri in-app'),
          ),
        );
      }
    }
    if (!opened) opened = await openClickableMessageUrl(normalized);
    if (opened || !mounted) return;
    await _showOpenFailure(normalized: normalized);
  }

  Future<void> _showOpenFailure({required String? normalized}) async {
    if (normalized != null) {
      await Clipboard.setData(ClipboardData(text: normalized));
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          normalized == null
              ? 'Не удалось открыть ссылку'
              : 'Не удалось открыть ссылку, она скопирована',
        ),
      ),
    );
  }
}
