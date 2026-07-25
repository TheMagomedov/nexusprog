import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../models/chat.dart';
import '../models/group_member.dart';
import '../models/message.dart';
import '../models/user.dart';
import 'api_client.dart';
import 'auth_service.dart';

class ChatService {
  final Dio _dio;
  // Сохраняем переданный AuthService, чтобы не ломать существующих
  // вызывающих (некоторые экраны могли бы тянуть из него поля). Сами
  // запросы идут через единый [ApiClient.I.dio] с корректным
  // single-flight refresh на 401 — отдельный интерсептор тут не нужен.
  // ignore: unused_field
  final AuthService _authService;

  ChatService({required AuthService authService})
    : _authService = authService,
      _dio = ApiClient.I.dio;

  // ─────────────────────────────────────────────
  // 🔧 Утилиты
  // ─────────────────────────────────────────────
  String _dioErrorMessage(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'Превышено время ожидания. Проверьте соединение.';
      case DioExceptionType.connectionError:
        return 'Нет подключения к серверу.';
      case DioExceptionType.badResponse:
        return 'Неверный ответ сервера (${e.response?.statusCode}).';
      case DioExceptionType.cancel:
        return 'Запрос был отменён.';
      default:
        return 'Сетевая ошибка: ${e.message ?? "неизвестно"}';
    }
  }

  int _toInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  Map<String, dynamic>? _toMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    return null;
  }

  bool _isSuccess(int? status) => status == 200 || status == 201;

  void _warnStatus(String method, int? status) =>
      debugPrint('⚠️ $method: статус $status');

  /// Достаёт человекочитаемое описание ошибки из ответа FastAPI:
  /// {"detail": "..."} или {"detail": [{"msg": "..."}]} (валидационная).
  String? _extractServerError(dynamic body, int? status) {
    try {
      if (body is Map) {
        final detail = body['detail'];
        if (detail is String && detail.isNotEmpty) return detail;
        if (detail is List && detail.isNotEmpty) {
          final first = detail.first;
          if (first is Map && first['msg'] is String) {
            return first['msg'] as String;
          }
        }
        final msg = body['message'];
        if (msg is String && msg.isNotEmpty) return msg;
      } else if (body is String && body.isNotEmpty && body.length < 300) {
        return body;
      }
    } catch (_) {}
    if (status != null) return 'Сервер вернул ошибку $status';
    return null;
  }

  List<dynamic> _extractList(dynamic data, {List<String> keys = const []}) {
    if (data is List) return data;
    if (data is Map<String, dynamic>) {
      for (final key in keys) {
        if (data[key] is List) return data[key] as List;
      }
      for (final key in ['items', 'data', 'results', 'messages', 'chats']) {
        if (data[key] is List) return data[key] as List;
      }
    }
    return [];
  }

  // ─────────────────────────────────────────────
  // 👤 Пользователи
  // ─────────────────────────────────────────────
  Future<User?> findUserByUsername(String username) async {
    try {
      // Приводим к нижнему регистру: бэкенд хранит username в lower
      // и теперь ищет case-insensitive, но даём ему уже чистый ввод.
      final clean = username.replaceAll('@', '').trim().toLowerCase();
      if (clean.isEmpty) return null;
      final response = await _dio.get(
        '/users/find',
        queryParameters: {'identifier': clean},
      );
      final map = _toMap(response.data);
      if (response.statusCode == 200 && map != null) {
        return User.fromJson(map);
      }
      _warnStatus('findUserByUsername', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ findUserByUsername: ${_dioErrorMessage(e)}');
      return null;
    } catch (e) {
      debugPrint('❌ findUserByUsername: $e');
      return null;
    }
  }

  Future<List<User>> searchUsers(String query, {int limit = 20}) async {
    final clean = query.replaceAll('@', '').trim().toLowerCase();
    if (clean.length < 2) return const [];
    try {
      final response = await _dio.get<dynamic>(
        '/users/search',
        queryParameters: {'q': clean, 'limit': limit},
      );
      if (response.statusCode == 200 && response.data is List) {
        final users = (response.data as List)
            .whereType<Map<String, dynamic>>()
            .map(User.fromJson)
            .toList();
        if (users.isNotEmpty) return users;
      }
      final exact = await findUserByUsername(clean);
      if (exact != null) return [exact];
      if (response.statusCode != 200) {
        _warnStatus('searchUsers', response.statusCode);
      }
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ searchUsers: ${_dioErrorMessage(e)}');
      return const [];
    } catch (e) {
      debugPrint('❌ searchUsers: $e');
      return const [];
    }
  }

  Future<List<User>> getContacts() async {
    try {
      final response = await _dio.get<dynamic>('/contacts/');
      if (response.statusCode == 200 && response.data is List) {
        return (response.data as List)
            .whereType<Map<String, dynamic>>()
            .map(User.fromJson)
            .toList();
      }
      _warnStatus('getContacts', response.statusCode);
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ getContacts: ${_dioErrorMessage(e)}');
      return const [];
    } catch (e) {
      debugPrint('❌ getContacts: $e');
      return const [];
    }
  }

  Future<User?> addContact(String userId) async {
    if (userId.trim().isEmpty) return null;
    try {
      final response = await _dio.post<dynamic>(
        '/contacts/',
        data: {'user_id': userId},
      );
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) {
        return User.fromJson(map);
      }
      _warnStatus('addContact', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ addContact: ${_dioErrorMessage(e)}');
      return null;
    } catch (e) {
      debugPrint('❌ addContact: $e');
      return null;
    }
  }

  Future<bool> removeContact(String userId) async {
    if (userId.trim().isEmpty) return false;
    try {
      final response = await _dio.delete<dynamic>('/contacts/$userId');
      if (response.statusCode == 200 || response.statusCode == 204) {
        return true;
      }
      _warnStatus('removeContact', response.statusCode);
      return false;
    } on DioException catch (e) {
      debugPrint('❌ removeContact: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ removeContact: $e');
      return false;
    }
  }

  Future<User?> getUserById(String userId) async {
    try {
      if (userId.trim().isEmpty) return null;
      final response = await _dio.get('/users/$userId');
      final map = _toMap(response.data);
      if (response.statusCode == 200 && map != null) {
        return User.fromJson(map);
      }
      _warnStatus('getUserById', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ getUserById: ${_dioErrorMessage(e)}');
      return null;
    } catch (e) {
      debugPrint('❌ getUserById: $e');
      return null;
    }
  }

  // ─────────────────────────────────────────────
  // 💬 Чаты
  // ─────────────────────────────────────────────
  Future<List<Chat>> getChats() async {
    try {
      final response = await _dio.get('/chats/');
      if (response.statusCode == 200 && response.data != null) {
        final list = _extractList(response.data, keys: ['chats']);
        debugPrint('📋 getChats: ${list.length} чатов');
        return list
            .whereType<Map<String, dynamic>>()
            .map(Chat.fromJson)
            .toList();
      }
      _warnStatus('getChats', response.statusCode);
      return [];
    } on DioException catch (e) {
      debugPrint('❌ getChats: ${_dioErrorMessage(e)}');
      return [];
    } catch (e) {
      debugPrint('❌ getChats: $e');
      return [];
    }
  }

  Future<Chat?> getChat(String chatId) async {
    if (chatId.trim().isEmpty) return null;
    try {
      final response = await _dio.get('/chats/$chatId');
      final map = _toMap(response.data);
      if (response.statusCode == 200 && map != null) {
        return Chat.fromJson(map);
      }
      _warnStatus('getChat', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ getChat: ${_dioErrorMessage(e)}');
      return null;
    }
  }

  Future<Chat?> getSavedChat() async {
    try {
      final response = await _dio.get('/chats/saved');
      final map = _toMap(response.data);
      if (response.statusCode == 200 && map != null) {
        return Chat.fromJson(map);
      }
      _warnStatus('getSavedChat', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ getSavedChat: ${_dioErrorMessage(e)}');
      return null;
    }
  }

  Future<Chat?> getPersonalChatByUser(String peerId) async {
    if (peerId.trim().isEmpty) return null;
    try {
      final response = await _dio.get('/chats/by-user/$peerId');
      final map = _toMap(response.data);
      if (response.statusCode == 200 && map != null) {
        return Chat.fromJson(map);
      }
      _warnStatus('getPersonalChatByUser', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ getPersonalChatByUser: ${_dioErrorMessage(e)}');
      return null;
    }
  }

  Future<Map<String, dynamic>> globalSearch({
    required String query,
    String type = 'all',
    String? fromUserId,
    DateTime? dateFrom,
    DateTime? dateTo,
    bool onlyFiles = false,
    bool onlyLinks = false,
    int limit = 30,
  }) async {
    final clean = query.trim();
    if (clean.isEmpty &&
        fromUserId == null &&
        dateFrom == null &&
        dateTo == null &&
        !onlyFiles &&
        !onlyLinks) {
      return const {
        'messages': <dynamic>[],
        'users': <dynamic>[],
        'groups': <dynamic>[],
        'channels': <dynamic>[],
      };
    }
    try {
      final response = await _dio.get<dynamic>(
        '/search',
        queryParameters: {
          'q': clean,
          'type': type,
          'from_user_id': ?fromUserId,
          'date_from': ?dateFrom?.toIso8601String(),
          'date_to': ?dateTo?.toIso8601String(),
          'only_files': onlyFiles,
          'only_links': onlyLinks,
          'limit': limit,
        },
      );
      final map = _toMap(response.data);
      if (response.statusCode == 200 && map != null) return map;
      _warnStatus('globalSearch', response.statusCode);
      return const {};
    } on DioException catch (e) {
      debugPrint('❌ globalSearch: ${_dioErrorMessage(e)}');
      return const {};
    }
  }

  Future<Chat?> createPersonalChat(String peerId) async {
    try {
      if (peerId.trim().isEmpty) return null;
      final response = await _dio.post(
        '/chats/',
        data: {
          'type': 'personal',
          'participant_ids': [peerId],
        },
      );
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) {
        final chat = Chat.fromJson(map);
        debugPrint('✅ createPersonalChat: id=${chat.id}');
        return chat;
      }
      if (response.statusCode == 409) {
        debugPrint('ℹ️ createPersonalChat: чат уже существует');
        return await getPersonalChatByUser(peerId) ?? _getExistingChat(peerId);
      }
      _warnStatus('createPersonalChat', response.statusCode);
      return await getPersonalChatByUser(peerId) ?? _getExistingChat(peerId);
    } on DioException catch (e) {
      debugPrint('❌ createPersonalChat: ${_dioErrorMessage(e)}');
      return null;
    } catch (e) {
      debugPrint('❌ createPersonalChat: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> sendMessageRequest({
    required String toUserId,
    String? text,
  }) async {
    if (toUserId.trim().isEmpty) return null;
    try {
      final response = await _dio.post(
        '/chats/message-requests',
        data: {
          'to_user_id': toUserId,
          if (text?.trim().isNotEmpty == true) 'text': text!.trim(),
        },
      );
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) return map;
      _warnStatus('sendMessageRequest', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ sendMessageRequest: ${_dioErrorMessage(e)}');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> listMessageRequests({
    String box = 'incoming',
  }) async {
    try {
      final response = await _dio.get(
        '/chats/message-requests',
        queryParameters: {'box': box},
      );
      if (_isSuccess(response.statusCode)) {
        return _extractList(
          response.data,
        ).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      }
      _warnStatus('listMessageRequests', response.statusCode);
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ listMessageRequests: ${_dioErrorMessage(e)}');
      return const [];
    }
  }

  Future<Chat?> decideMessageRequest(
    String requestId, {
    required String action,
    String? reason,
  }) async {
    try {
      final response = await _dio.post(
        '/chats/message-requests/$requestId',
        data: {
          'action': action,
          if (reason?.trim().isNotEmpty == true) 'reason': reason!.trim(),
        },
      );
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) {
        final chatMap = _toMap(map['chat']);
        return chatMap == null ? null : Chat.fromJson(chatMap);
      }
      _warnStatus('decideMessageRequest', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ decideMessageRequest: ${_dioErrorMessage(e)}');
      return null;
    }
  }

  Future<Chat?> createChatByUsername(String username) async {
    final peer = await findUserByUsername(username);
    if (peer == null) {
      debugPrint('⚠️ createChatByUsername: пользователь "$username" не найден');
      return null;
    }
    return createPersonalChat(peer.id);
  }

  Future<Chat?> _getExistingChat(String peerId) async {
    try {
      final chats = await getChats();
      for (final chat in chats) {
        if (chat.type == 'personal' && chat.participantIds.contains(peerId)) {
          return chat;
        }
      }
      final direct = await getPersonalChatByUser(peerId);
      if (direct != null) return direct;
      debugPrint('⚠️ _getExistingChat: чат с $peerId не найден');
      return null;
    } catch (e) {
      debugPrint('❌ _getExistingChat: $e');
      return null;
    }
  }

  Future<Chat?> createGroupChat({
    required String name,
    required List<String> participantIds,
    String? avatarUrl,
  }) async {
    if (name.trim().isEmpty) return null;
    try {
      final response = await _dio.post(
        '/chats/',
        data: {
          'type': 'group',
          'title': name.trim(),
          'participant_ids': participantIds,
          'avatar_url': ?avatarUrl,
        },
      );
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) {
        final chat = Chat.fromJson(map);
        debugPrint('✅ createGroupChat: id=${chat.id} name="${chat.name}"');
        return chat;
      }
      _warnStatus('createGroupChat', response.statusCode);
      throw Exception(_extractServerError(response.data, response.statusCode));
    } on DioException catch (e) {
      debugPrint('❌ createGroupChat: ${_dioErrorMessage(e)}');
      throw Exception(
        _extractServerError(e.response?.data, e.response?.statusCode) ??
            _dioErrorMessage(e),
      );
    }
  }

  Future<bool> patchChat(String chatId, Map<String, dynamic> data) async {
    try {
      final response = await _dio.patch('/chats/$chatId', data: data);
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ patchChat: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ patchChat: $e');
      return false;
    }
  }

  Future<bool> createChannelChat(String title) async {
    final chat = await createChannelChatAndReturn(title);
    return chat != null;
  }

  /// Создаёт канал. Бросает [Exception] с понятным сообщением,
  /// если сервер вернул ошибку — чтобы UI мог её показать.
  Future<Chat?> createChannelChatAndReturn(
    String title, {
    List<String> participantIds = const [],
    String? description,
    bool isPublic = false,
    bool requiresApproval = false,
  }) async {
    try {
      final response = await _dio.post(
        '/chats/',
        data: {
          'type': 'channel',
          'title': title.trim(),
          'participant_ids': participantIds,
          'is_public': isPublic,
          'requires_approval': requiresApproval,
          if (description != null && description.trim().isNotEmpty)
            'description': description.trim(),
        },
      );
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) {
        return Chat.fromJson(map);
      }
      _warnStatus('createChannelChatAndReturn', response.statusCode);
      throw Exception(_extractServerError(response.data, response.statusCode));
    } on DioException catch (e) {
      debugPrint('❌ createChannelChatAndReturn: ${_dioErrorMessage(e)}');
      throw Exception(
        _extractServerError(e.response?.data, e.response?.statusCode) ??
            _dioErrorMessage(e),
      );
    }
  }

  // ─────────────────────────────────────────────
  // 🎟  Invite-коды
  // ─────────────────────────────────────────────

  /// Сгенерировать новый invite-код (живёт 24 часа). Возвращает map
  /// с полями code/url/expires_at.
  Future<Map<String, dynamic>?> createInvite(String chatId) async {
    try {
      final response = await _dio.post('/chats/$chatId/invites');
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) return map;
      _warnStatus('createInvite', response.statusCode);
      throw Exception(_extractServerError(response.data, response.statusCode));
    } on DioException catch (e) {
      debugPrint('❌ createInvite: ${_dioErrorMessage(e)}');
      throw Exception(
        _extractServerError(e.response?.data, e.response?.statusCode) ??
            _dioErrorMessage(e),
      );
    }
  }

  Future<List<Map<String, dynamic>>> listInvites(String chatId) async {
    try {
      final response = await _dio.get('/chats/$chatId/invites');
      if (_isSuccess(response.statusCode)) {
        final list = _extractList(response.data);
        return list
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
      _warnStatus('listInvites', response.statusCode);
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ listInvites: ${_dioErrorMessage(e)}');
      return const [];
    }
  }

  Future<bool> revokeInvite(String chatId, String code) async {
    try {
      final response = await _dio.delete('/chats/$chatId/invites/$code');
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ revokeInvite: ${_dioErrorMessage(e)}');
      return false;
    }
  }

  /// Подписаться по коду. Возвращает [Chat] если стали участником сразу,
  /// либо null если создалась заявка (ждём одобрения).
  /// Бросает [Exception] на ошибку (просрочен/отозван/неверный).
  Future<({Chat? chat, bool pending, String? message})> joinByCode(
    String code,
  ) async {
    try {
      final response = await _dio.post(
        '/chats/join-by-code',
        data: {'code': code.trim()},
      );
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) {
        if (map['status'] == 'pending') {
          return (
            chat: null,
            pending: true,
            message: map['detail']?.toString(),
          );
        }
        return (chat: Chat.fromJson(map), pending: false, message: null);
      }
      _warnStatus('joinByCode', response.statusCode);
      throw Exception(_extractServerError(response.data, response.statusCode));
    } on DioException catch (e) {
      debugPrint('❌ joinByCode: ${_dioErrorMessage(e)}');
      throw Exception(
        _extractServerError(e.response?.data, e.response?.statusCode) ??
            _dioErrorMessage(e),
      );
    }
  }

  // ─────────────────────────────────────────────
  // 📥 Заявки на вступление (для админов)
  // ─────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> listJoinRequests(String chatId) async {
    try {
      final response = await _dio.get('/chats/$chatId/join-requests');
      if (_isSuccess(response.statusCode)) {
        final list = _extractList(response.data);
        return list
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
      _warnStatus('listJoinRequests', response.statusCode);
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ listJoinRequests: ${_dioErrorMessage(e)}');
      return const [];
    }
  }

  Future<bool> decideJoinRequest(
    String chatId,
    String userId, {
    required bool approve,
  }) async {
    try {
      final response = await _dio.post(
        '/chats/$chatId/join-requests/$userId',
        data: {'action': approve ? 'approve' : 'reject'},
      );
      return _isSuccess(response.statusCode);
    } on DioException catch (e) {
      debugPrint('❌ decideJoinRequest: ${_dioErrorMessage(e)}');
      return false;
    }
  }

  /// Публичный поиск групп по подстроке в названии.
  Future<List<Map<String, dynamic>>> searchGroups(
    String query, {
    int limit = 20,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    try {
      final response = await _dio.get(
        '/chats/search/groups',
        queryParameters: {'q': q, 'limit': limit},
      );
      if (_isSuccess(response.statusCode)) {
        final list = _extractList(response.data);
        return list
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
      _warnStatus('searchGroups', response.statusCode);
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ searchGroups: ${_dioErrorMessage(e)}');
      return const [];
    }
  }

  /// Публичный поиск каналов по подстроке в названии.
  /// Возвращает короткие карточки (title + subscribers + is_member).
  Future<List<Map<String, dynamic>>> searchChannels(
    String query, {
    int limit = 20,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    try {
      final response = await _dio.get(
        '/chats/search/channels',
        queryParameters: {'q': q, 'limit': limit},
      );
      if (_isSuccess(response.statusCode)) {
        final list = _extractList(response.data);
        return list
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
      _warnStatus('searchChannels', response.statusCode);
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ searchChannels: ${_dioErrorMessage(e)}');
      return const [];
    } catch (e) {
      debugPrint('❌ searchChannels: $e');
      return const [];
    }
  }

  /// Уведомить сервер об инициации звонка — сервер пушит incoming_call
  /// получателю через основной WS. Возвращает {call_id, ...}.
  Future<Map<String, dynamic>?> startCall({
    required String toUserId,
    required String callType, // 'audio' | 'video'
  }) async {
    try {
      final response = await _dio.post(
        '/calls/start',
        data: {'to_user_id': toUserId, 'call_type': callType},
      );
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) return map;
      _warnStatus('startCall', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ startCall: ${_dioErrorMessage(e)}');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> getCallHistory({int limit = 50}) async {
    try {
      final response = await _dio.get(
        '/calls/history',
        queryParameters: {'limit': limit},
      );
      if (_isSuccess(response.statusCode)) {
        final list = _extractList(response.data);
        return list
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
      _warnStatus('getCallHistory', response.statusCode);
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ getCallHistory: ${_dioErrorMessage(e)}');
      return const [];
    } catch (e) {
      debugPrint('❌ getCallHistory: $e');
      return const [];
    }
  }

  /// Подписаться на публичный канал. Возвращает [Chat] если приняты,
  /// или [pending=true] если канал требует подтверждения.
  Future<({Chat? chat, bool pending, String? message})> joinChannel(
    String chatId,
  ) async {
    try {
      final response = await _dio.post('/chats/$chatId/join');
      final map = _toMap(response.data);
      if (_isSuccess(response.statusCode) && map != null) {
        if (map['status'] == 'pending') {
          return (
            chat: null,
            pending: true,
            message: map['detail']?.toString(),
          );
        }
        return (chat: Chat.fromJson(map), pending: false, message: null);
      }
      _warnStatus('joinChannel', response.statusCode);
      throw Exception(_extractServerError(response.data, response.statusCode));
    } on DioException catch (e) {
      debugPrint('❌ joinChannel: ${_dioErrorMessage(e)}');
      throw Exception(
        _extractServerError(e.response?.data, e.response?.statusCode) ??
            _dioErrorMessage(e),
      );
    }
  }

  /// Удалить чат.
  ///
  /// [forEveryone]:
  /// • personal + true  → soft-delete у обоих участников.
  /// • personal + false → удалить только у себя (чат остаётся у собеседника).
  /// • group/channel + true (только owner) → удалить чат полностью.
  /// • group/channel + false → выйти из чата (обычное поведение).
  Future<bool> deleteChat(String chatId, {bool forEveryone = false}) async {
    try {
      final response = await _dio.delete(
        '/chats/$chatId',
        queryParameters: {'for_everyone': forEveryone},
      );
      return response.statusCode == 200 ||
          response.statusCode == 201 ||
          response.statusCode == 204;
    } on DioException catch (e) {
      // 404 (чата нет) или 403 (мы уже не участник) — чат для нас
      // уже считается удалённым, клиент должен почистить кэш.
      final code = e.response?.statusCode;
      if (code == 404 || code == 403) {
        debugPrint('ℹ️ deleteChat: server says $code — treating as deleted');
        return true;
      }
      debugPrint('❌ deleteChat: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ deleteChat: $e');
      return false;
    }
  }

  /// Включить/выключить уведомления для чата у текущего пользователя.
  Future<bool> setChatMuted(String chatId, bool muted) async {
    try {
      final response = await _dio.patch(
        '/chats/$chatId/notifications',
        data: {'muted': muted},
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ setChatMuted: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ setChatMuted: $e');
      return false;
    }
  }

  Future<bool> archiveChat(String chatId, {bool archive = true}) async {
    try {
      final response = await _dio.patch(
        '/chats/$chatId',
        data: {'is_archived': archive},
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ archiveChat: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ archiveChat: $e');
      return false;
    }
  }

  Future<bool> clearHistoryForMe(String chatId) async {
    try {
      final response = await _dio.delete('/chats/$chatId/history/me');
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ clearHistoryForMe: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ clearHistoryForMe: $e');
      return false;
    }
  }

  Future<bool> clearHistoryForEveryone(String chatId) async {
    try {
      final response = await _dio.delete('/chats/$chatId/history/all');
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ clearHistoryForEveryone: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ clearHistoryForEveryone: $e');
      return false;
    }
  }

  // ─────────────────────────────────────────────
  // 🔍 Поиск сообщений в чате
  // ─────────────────────────────────────────────
  Future<List<Message>> searchMessages(
    String chatId,
    String query, {
    int limit = 50,
  }) async {
    final clean = query.trim();
    if (chatId.isEmpty || clean.isEmpty) return const [];
    try {
      final response = await _dio.get<dynamic>(
        '/messages/search',
        queryParameters: {'chat_id': chatId, 'q': clean, 'limit': limit},
      );
      if (response.statusCode == 200 && response.data != null) {
        final list = _extractList(response.data, keys: ['messages']);
        return list
            .whereType<Map<String, dynamic>>()
            .map(Message.fromJson)
            .toList();
      }
      return const [];
    } on DioException catch (e) {
      debugPrint('❌ searchMessages: ${_dioErrorMessage(e)}');
      return const [];
    }
  }

  // ─────────────────────────────────────────────
  // 📨 Сообщения
  // ─────────────────────────────────────────────
  Future<List<Message>> getMessages(
    String chatId, {
    int limit = 50,
    String? before,
    String? currentUserId,
  }) async {
    try {
      if (chatId.trim().isEmpty) {
        debugPrint('❌ getMessages: chatId пустой!');
        return [];
      }
      final response = await _dio.get(
        '/messages/$chatId',
        queryParameters: {'limit': limit, 'before': ?before},
      );
      if (response.statusCode == 200 && response.data != null) {
        final list = _extractList(response.data, keys: ['messages']);
        debugPrint('📨 getMessages raw count: ${list.length}');
        final messages = list
            .whereType<Map<String, dynamic>>()
            .map((json) => Message.fromJson(json, currentUserId: currentUserId))
            .toList();
        messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        debugPrint('✅ getMessages: ${messages.length} сообщений загружено');
        return messages;
      }
      debugPrint(
        '⚠️ getMessages статус: ${response.statusCode} '
        '| data: ${response.data}',
      );
      return [];
    } on DioException catch (e) {
      debugPrint('❌ getMessages: ${_dioErrorMessage(e)}');
      return [];
    } catch (e) {
      debugPrint('❌ getMessages: $e');
      return [];
    }
  }

  Future<Message?> sendMessageHttp(
    String chatId,
    String text, {
    String? currentUserId,
    String? replyToMessageId,
  }) async {
    try {
      if (chatId.trim().isEmpty || text.trim().isEmpty) return null;
      final body = <String, dynamic>{'chat_id': chatId, 'text': text.trim()};
      if (replyToMessageId != null && replyToMessageId.isNotEmpty) {
        body['reply_to'] = replyToMessageId;
      }
      final response = await _dio.post('/messages/', data: body);

      dynamic rawData = response.data;
      if (rawData is Map<String, dynamic> && rawData['message'] is Map) {
        rawData = rawData['message'];
      }
      final map = _toMap(rawData);
      if (_isSuccess(response.statusCode) && map != null) {
        final msg = Message.fromJson(map, currentUserId: currentUserId);
        debugPrint('✅ sendMessageHttp: id=${msg.id} text="${msg.text}"');
        return msg;
      }
      debugPrint(
        '⚠️ sendMessageHttp статус: ${response.statusCode} '
        '| data: ${response.data}',
      );
      return null;
    } on DioException catch (e) {
      // Ошибки сети пробрасываем наверх — caller решает что делать
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.connectionTimeout) {
        rethrow;
      }
      debugPrint('❌ sendMessageHttp: ${_dioErrorMessage(e)}');
      return null;
    } catch (e) {
      debugPrint('❌ sendMessageHttp: $e');
      return null;
    }
  }

  Future<Message?> sendMessageWithAttachment(
    String chatId, {
    required String text,
    required List<Map<String, dynamic>> attachments,
    String? currentUserId,
    String? replyToMessageId,
  }) async {
    try {
      if (chatId.trim().isEmpty) return null;
      final body = <String, dynamic>{
        'chat_id': chatId,
        'text': text,
        'attachments': attachments,
      };
      if (replyToMessageId != null && replyToMessageId.isNotEmpty) {
        body['reply_to'] = replyToMessageId;
      }
      final response = await _dio.post('/messages/', data: body);

      dynamic rawData = response.data;
      if (rawData is Map<String, dynamic> && rawData['message'] is Map) {
        rawData = rawData['message'];
      }
      final map = _toMap(rawData);
      if (_isSuccess(response.statusCode) && map != null) {
        final msg = Message.fromJson(map, currentUserId: currentUserId);
        debugPrint('✅ sendMessageWithAttachment: id=${msg.id}');
        return msg;
      }
      debugPrint(
        '⚠️ sendMessageWithAttachment статус: '
        '${response.statusCode}',
      );
      return null;
    } on DioException catch (e) {
      debugPrint('❌ sendMessageWithAttachment: ${_dioErrorMessage(e)}');
      return null;
    } catch (e) {
      debugPrint('❌ sendMessageWithAttachment: $e');
      return null;
    }
  }

  Future<bool> editMessage(String messageId, String newText) async {
    try {
      if (messageId.trim().isEmpty || newText.trim().isEmpty) {
        return false;
      }
      final response = await _dio.patch(
        '/messages/$messageId',
        data: {'text': newText.trim()},
      );
      return response.statusCode == 200 ||
          response.statusCode == 201 ||
          response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ editMessage: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ editMessage: $e');
      return false;
    }
  }

  Future<bool> deleteMessageForMe(String messageId) async {
    try {
      final response = await _dio.delete(
        '/messages/$messageId',
        queryParameters: {'for_everyone': false},
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ deleteMessageForMe: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ deleteMessageForMe: $e');
      return false;
    }
  }

  Future<bool> deleteMessageForEveryone(String messageId) async {
    try {
      final response = await _dio.delete(
        '/messages/$messageId',
        queryParameters: {'for_everyone': true},
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ deleteMessageForEveryone: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ deleteMessageForEveryone: $e');
      return false;
    }
  }

  Future<Message?> forwardMessage({
    required String messageId,
    required String toChatId,
    String? currentUserId,
  }) async {
    try {
      if (messageId.trim().isEmpty || toChatId.trim().isEmpty) return null;
      final response = await _dio.post(
        '/messages/$messageId/forward',
        data: {'to_chat_id': toChatId},
      );
      dynamic rawData = response.data;
      if (rawData is Map<String, dynamic> && rawData['message'] is Map) {
        rawData = rawData['message'];
      }
      final map = _toMap(rawData);
      if (_isSuccess(response.statusCode) && map != null) {
        return Message.fromJson(map, currentUserId: currentUserId);
      }
      _warnStatus('forwardMessage', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ forwardMessage: ${_dioErrorMessage(e)}');
      return null;
    } catch (e) {
      debugPrint('❌ forwardMessage: $e');
      return null;
    }
  }

  Future<Message?> setMessagePinned(
    String messageId,
    bool pinned, {
    String? currentUserId,
  }) async {
    try {
      if (messageId.trim().isEmpty) return null;
      final response = pinned
          ? await _dio.post('/messages/$messageId/pin')
          : await _dio.delete('/messages/$messageId/pin');
      dynamic rawData = response.data;
      if (rawData is Map<String, dynamic> && rawData['message'] is Map) {
        rawData = rawData['message'];
      }
      final map = _toMap(rawData);
      if ((response.statusCode == 200 ||
              response.statusCode == 201 ||
              response.statusCode == 204) &&
          map != null) {
        return Message.fromJson(map, currentUserId: currentUserId);
      }
      _warnStatus('setMessagePinned', response.statusCode);
      return null;
    } on DioException catch (e) {
      debugPrint('❌ setMessagePinned: ${_dioErrorMessage(e)}');
      return null;
    } catch (e) {
      debugPrint('❌ setMessagePinned: $e');
      return null;
    }
  }

  // ─────────────────────────────────────────────
  // 🔢 Непрочитанные сообщения
  // ─────────────────────────────────────────────
  Future<int> getTotalUnreadCount() async {
    try {
      final response = await _dio.get('/chats/unread/total');
      final map = _toMap(response.data);
      if (response.statusCode == 200 && map != null) {
        return _toInt(map['total_unread'] ?? map['total'] ?? map['count']);
      }
    } on DioException catch (_) {
    } catch (_) {}
    try {
      final chats = await getChats();
      final total = chats.fold<int>(0, (sum, c) => sum + _toInt(c.unreadCount));
      debugPrint('📊 getTotalUnreadCount (fallback): $total');
      return total;
    } catch (e) {
      debugPrint('❌ getTotalUnreadCount fallback: $e');
      return 0;
    }
  }

  Future<int> getUnreadCount(String chatId) async {
    try {
      final response = await _dio.get('/chats/$chatId/unread');
      final map = _toMap(response.data);
      if (response.statusCode == 200 && map != null) {
        return _toInt(map['unread_count'] ?? map['count'] ?? map['unread']);
      }
      return 0;
    } on DioException catch (e) {
      debugPrint('❌ getUnreadCount: ${_dioErrorMessage(e)}');
      return 0;
    } catch (e) {
      debugPrint('❌ getUnreadCount: $e');
      return 0;
    }
  }

  // ─────────────────────────────────────────────
  // 👥 Участники группы
  // ─────────────────────────────────────────────
  Future<List<GroupMember>> getGroupMembers(String chatId) async {
    try {
      final response = await _dio.get('/chats/$chatId/members');
      if (response.statusCode == 200 && response.data != null) {
        final list = _extractList(response.data);
        return list
            .whereType<Map<String, dynamic>>()
            .map(GroupMember.fromJson)
            .toList();
      }
      _warnStatus('getGroupMembers', response.statusCode);
      return [];
    } on DioException catch (e) {
      debugPrint('❌ getGroupMembers: ${_dioErrorMessage(e)}');
      return [];
    } catch (e) {
      debugPrint('❌ getGroupMembers: $e');
      return [];
    }
  }

  Future<bool> updateMemberRole(
    String chatId,
    String userId,
    String role, {
    String? customTitle,
    Map<String, bool>? permissions,
  }) async {
    try {
      final body = <String, dynamic>{'role': role};
      if (customTitle != null) body['custom_title'] = customTitle;
      if (permissions != null) body['permissions'] = permissions;
      final response = await _dio.patch(
        '/chats/$chatId/members/$userId',
        data: body,
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ updateMemberRole: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ updateMemberRole: $e');
      return false;
    }
  }

  Future<bool> kickMember(String chatId, String userId) async {
    try {
      final response = await _dio.delete('/chats/$chatId/members/$userId');
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ kickMember: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ kickMember: $e');
      return false;
    }
  }

  Future<bool> addMemberToGroup(String chatId, String userId) async {
    try {
      final response = await _dio.post(
        '/chats/$chatId/members',
        data: {'user_id': userId},
      );
      return response.statusCode == 200 ||
          response.statusCode == 201 ||
          response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ addMemberToGroup: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ addMemberToGroup: $e');
      return false;
    }
  }

  Future<bool> markAsRead(String chatId, String messageId) async {
    try {
      final response = await _dio.post(
        '/chats/$chatId/read',
        data: {'message_id': messageId},
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      debugPrint('❌ markAsRead: ${_dioErrorMessage(e)}');
      return false;
    } catch (e) {
      debugPrint('❌ markAsRead: $e');
      return false;
    }
  }
}
