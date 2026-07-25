import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/auth_service.dart';
import 'package:nexus_chat/services/chat_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _Adapter implements HttpClientAdapter {
  RequestOptions? request;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    return ResponseBody.fromBytes(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'id': 'message-1',
          'chat_id': 'chat-1',
          'sender_id': 'me',
          'text': 'Тихо',
          'send_silently': true,
          'created_at': '2026-07-14T09:00:00Z',
        }),
      ),
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test(
    'quiet send is an explicit backend payload and message property',
    () async {
      final adapter = _Adapter();
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://api.nexus.test',
          validateStatus: (_) => true,
        ),
      )..httpClientAdapter = adapter;
      final service = ChatService(authService: AuthService(), dio: dio);

      final result = await service.sendMessageHttp(
        'chat-1',
        'Тихо',
        currentUserId: 'me',
        sendSilently: true,
      );

      expect(
        (adapter.request!.data as Map<String, dynamic>)['send_silently'],
        true,
      );
      expect(result?.sendSilently, isTrue);
    },
  );
}
