class ApiConfig {
  static const String _defaultBaseUrl = 'https://api.nexus-corp.ru/api';
  static const String _defaultWsUrl = 'wss://api.nexus-corp.ru/ws/';
  static const String _defaultCallSignalingUrl =
      'wss://api.nexus-corp.ru/api/calls/signal';
  static const String _configuredBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: _defaultBaseUrl,
  );
  static const String _configuredWsUrl = String.fromEnvironment(
    'WS_URL',
    defaultValue: _defaultWsUrl,
  );
  static const String _configuredCallSignalingUrl = String.fromEnvironment(
    'CALL_SIGNAL_URL',
    defaultValue: _defaultCallSignalingUrl,
  );

  static const String baseUrl = _configuredBaseUrl;
  static const String wsUrl = _configuredWsUrl;
  static const String callSignalingUrl = _configuredCallSignalingUrl;

  // Converts a server-relative path like /static/avatars/x.jpg
  // to a full URL the Avatar widget can load via CachedNetworkImage.
  static String? absoluteUrl(String? url) {
    final value = url?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('data:') || value.startsWith('blob:')) return value;
    if (value.startsWith('//')) return 'https:$value';

    final uri = Uri.tryParse(value);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      if (uri.scheme == 'http') {
        return uri.replace(scheme: 'https').toString();
      }
      return value;
    }

    if (value.startsWith('/')) return '$baseUrl$value';
    return '$baseUrl/$value';
  }
}
