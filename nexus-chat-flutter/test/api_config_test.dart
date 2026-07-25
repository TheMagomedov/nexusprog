import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/api_config.dart';

void main() {
  test('production endpoints use TLS hostnames', () {
    expect(ApiConfig.baseUrl, 'https://api.nexus-corp.ru/api');
    expect(ApiConfig.wsUrl, 'wss://api.nexus-corp.ru/ws/');
    expect(
      ApiConfig.callSignalingUrl,
      'wss://api.nexus-corp.ru/api/calls/signal',
    );

    for (final endpoint in <String>[
      ApiConfig.baseUrl,
      ApiConfig.wsUrl,
      ApiConfig.callSignalingUrl,
    ]) {
      expect(
        Uri.parse(endpoint).host,
        'api.nexus-corp.ru',
        reason: 'Server IP addresses must never be embedded in the app.',
      );
    }
  });
}
