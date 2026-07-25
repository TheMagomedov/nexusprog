class ApiConfig {
  static const String _defaultBaseUrl = 'http://10.0.2.2:8080';
  static const String _defaultWsUrl = 'ws://10.0.2.2:8080/ws';
  static const String _configuredBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: _defaultBaseUrl,
  );
  static const String _configuredWsUrl = String.fromEnvironment(
    'WS_URL',
    defaultValue: '',
  );

  static const String baseUrl = _configuredBaseUrl;
  static final String wsUrl = _configuredWsUrl.isNotEmpty
      ? _configuredWsUrl
      : (baseUrl == _defaultBaseUrl
            ? _defaultWsUrl
            : '${baseUrl.replaceFirst(RegExp(r'^http'), 'ws')}/ws');

  // Converts a server-relative path like /static/avatars/x.jpg
  // to a full URL the Avatar widget can load via CachedNetworkImage.
  static String? absoluteUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    return '$baseUrl$url';
  }
}
