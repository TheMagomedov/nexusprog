import 'package:dio/dio.dart';
import '../models/user.dart';
import 'api_client.dart';
import 'user_search_utils.dart';

class UserService {
  Future<User> findUserByUsername(String username) async {
    try {
      final clean = normalizeUserSearchInput(username);
      if (clean.isEmpty) {
        throw Exception('Empty username');
      }
      final response = await ApiClient.I.dio.get<dynamic>(
        '/users/find',
        queryParameters: {'identifier': clean},
      );
      if (response.statusCode == 200 && response.data is Map) {
        return User.fromJson((response.data as Map).cast<String, dynamic>());
      }
      if (response.statusCode == 404) {
        throw Exception('Пользователь с username "$username" не найден');
      }
      throw Exception('Ошибка поиска: ${response.statusCode}');
    } on DioException catch (e) {
      throw Exception('Ошибка поиска: ${e.message}');
    }
  }

  Future<List<User>> searchUsers(
    String query, {
    int limit = 20,
    String? currentUserId,
  }) async {
    try {
      final clean = normalizeUserSearchInput(query);
      if (clean.length < 2) return const [];
      final response = await ApiClient.I.dio.get<dynamic>(
        '/users/search',
        queryParameters: {'q': clean, 'limit': limit},
      );
      if (response.statusCode == 200) {
        final users = parseUserSearchResults(
          response.data,
          query: clean,
          currentUserId: currentUserId,
        );
        if (users.isNotEmpty) return users;
        try {
          final exact = await findUserByUsername(clean);
          if (exact.id.trim().isNotEmpty && exact.id != currentUserId?.trim()) {
            return [exact];
          }
        } catch (_) {
          // Exact lookup keeps search compatible with older backend behavior.
        }
        return const [];
      }
      throw Exception('Ошибка поиска: ${response.statusCode}');
    } on DioException catch (e) {
      throw Exception('Ошибка поиска: ${e.message}');
    }
  }

  Future<User> getUserById(String userId) async {
    try {
      final response = await ApiClient.I.dio.get<dynamic>('/users/$userId');
      if (response.statusCode == 200 && response.data is Map) {
        return User.fromJson((response.data as Map).cast<String, dynamic>());
      }
      if (response.statusCode == 404) {
        throw Exception('Пользователь с id "$userId" не найден');
      }
      throw Exception('Ошибка получения пользователя: ${response.statusCode}');
    } on DioException catch (e) {
      throw Exception('Ошибка получения пользователя: ${e.message}');
    }
  }
}
