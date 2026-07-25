import 'package:dio/dio.dart';

import 'api_client.dart';

class GroupRoomToken {
  const GroupRoomToken({
    required this.url,
    required this.token,
    required this.room,
    required this.e2eeKey,
    required this.expiresAt,
    required this.ttl,
  });

  final String url;
  final String token;
  final String room;
  final String e2eeKey;
  final DateTime? expiresAt;
  final int ttl;

  factory GroupRoomToken.fromJson(Map<String, dynamic> json) {
    final ttlRaw = json['ttl'];
    return GroupRoomToken(
      url: json['url']?.toString().trim() ?? '',
      token: json['token']?.toString().trim() ?? '',
      room: json['room']?.toString().trim() ?? '',
      e2eeKey:
          json['e2ee_key']?.toString().trim() ??
          json['e2eeKey']?.toString().trim() ??
          '',
      expiresAt: DateTime.tryParse(json['expires_at']?.toString() ?? ''),
      ttl: ttlRaw is num ? ttlRaw.toInt() : int.tryParse('$ttlRaw') ?? 0,
    );
  }

  bool get isUsable => url.isNotEmpty && token.isNotEmpty && room.isNotEmpty;
}

class GroupCallService {
  const GroupCallService();

  Future<GroupRoomToken> createRoomToken({
    required String chatId,
    required bool video,
    required bool notify,
  }) async {
    final response = await ApiClient.I.dio.post<dynamic>(
      '/calls/group-room-token',
      data: {'chat_id': chatId, 'video': video, 'notify': notify},
      options: Options(contentType: Headers.jsonContentType),
    );
    if ((response.statusCode ?? 0) < 200 ||
        (response.statusCode ?? 0) >= 300 ||
        response.data is! Map) {
      throw Exception('Не удалось подключиться к групповому звонку');
    }
    final token = GroupRoomToken.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
    if (!token.isUsable) {
      throw Exception('Не удалось подготовить звонок');
    }
    return token;
  }
}
