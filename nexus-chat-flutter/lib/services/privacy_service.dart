import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/user.dart';
import 'api_client.dart';

class PrivacyService {
  Future<Map<String, dynamic>> getSettings() async {
    final response = await ApiClient.I.dio.get<dynamic>('/users/me/privacy');
    if (response.statusCode == 200 && response.data is Map) {
      return Map<String, dynamic>.from(response.data as Map);
    }
    return const {};
  }

  Future<bool> updateSettings(Map<String, dynamic> values) async {
    if (values.isEmpty) return true;
    final response = await ApiClient.I.dio.put<dynamic>(
      '/users/me/privacy',
      data: values,
      options: Options(contentType: Headers.jsonContentType),
    );
    return response.statusCode != null &&
        response.statusCode! >= 200 &&
        response.statusCode! < 300;
  }

  Future<List<User>> getBlockedUsers() async {
    final response = await ApiClient.I.dio.get<dynamic>('/users/me/blocked');
    if (response.statusCode == 200 && response.data is List) {
      return (response.data as List)
          .whereType<Map>()
          .map((json) => User.fromJson(Map<String, dynamic>.from(json)))
          .toList(growable: false);
    }
    return const [];
  }

  Future<bool> blockUser(String userId) async {
    return _statusOk(await ApiClient.I.dio.post<dynamic>('/users/$userId/block'));
  }

  Future<bool> unblockUser(String userId) async {
    return _statusOk(
      await ApiClient.I.dio.delete<dynamic>('/users/$userId/block'),
    );
  }

  Future<bool> reportUser(String userId, String reason) async {
    final response = await ApiClient.I.dio.post<dynamic>(
      '/users/$userId/report',
      data: {'reason': reason},
      options: Options(contentType: Headers.jsonContentType),
    );
    if (!_statusOk(response)) {
      debugPrint('reportUser failed: ${response.statusCode} ${response.data}');
      return false;
    }
    return true;
  }

  bool _statusOk(Response<dynamic> response) =>
      response.statusCode != null &&
      response.statusCode! >= 200 &&
      response.statusCode! < 300;
}
