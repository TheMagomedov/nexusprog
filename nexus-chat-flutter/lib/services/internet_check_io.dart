import 'dart:io';

Future<bool> hasInternetAccess({
  required String wsUrl,
  required String baseUrl,
}) async {
  try {
    final wsHost = Uri.tryParse(wsUrl)?.host;
    final apiHost = Uri.tryParse(baseUrl)?.host;
    final host = (wsHost != null && wsHost.isNotEmpty)
        ? wsHost
        : (apiHost ?? '');
    if (host.isEmpty) return true;
    if (host == 'localhost' || host == '127.0.0.1' || host == '10.0.2.2') {
      return true;
    }
    if (InternetAddress.tryParse(host) != null) return true;
    final result = await InternetAddress.lookup(
      host,
    ).timeout(const Duration(seconds: 3));
    return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
  } catch (_) {
    // Do not block the websocket on a DNS preflight failure. Some mobile
    // networks/private DNS providers intermittently fail this lookup while the
    // real TLS websocket connection can still recover through its own retry
    // path.
    return true;
  }
}
