// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:async';
import 'dart:html' as html;

import 'package:http/http.dart' as http;

Future<bool> hasInternetAccess({
  required String wsUrl,
  required String baseUrl,
}) async {
  if (html.window.navigator.onLine == false) return false;

  final uri = _probeUri(baseUrl);
  if (uri == null) return true;

  try {
    final response = await http
        .head(
          uri,
          headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
        )
        .timeout(const Duration(seconds: 3));
    return response.statusCode > 0;
  } catch (_) {
    // Browser online/offline is the only reliable cross-browser signal when
    // a preflight, captive portal, or proxy blocks the lightweight probe.
    return html.window.navigator.onLine != false;
  }
}

Uri? _probeUri(String baseUrl) {
  final parsed = Uri.tryParse(baseUrl.trim());
  if (parsed == null || parsed.scheme.isEmpty || parsed.host.isEmpty) {
    return null;
  }

  final normalizedPath = parsed.path.endsWith('/')
      ? parsed.path
      : '${parsed.path}/';
  return parsed.replace(
    path: normalizedPath,
    queryParameters: {
      ...parsed.queryParameters,
      '_': DateTime.now().millisecondsSinceEpoch.toString(),
    },
  );
}
