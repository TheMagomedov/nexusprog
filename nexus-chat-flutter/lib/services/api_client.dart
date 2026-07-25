import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'api_config.dart';
import 'secure_storage_service.dart';

/// Глобальный HTTP-клиент с корректным single-flight refresh-token потоком.
///
/// Что закрывает:
///  - Гонку «N параллельных запросов поймали 401» — раньше каждый запускал
///    свой refresh, что приводило к серии refresh-запросов и иногда к
///    несогласованным токенам. Теперь refresh ровно один; параллельные
///    запросы ждут общий [Completer] и переотправляются с новым токеном.
///  - Дублирование интерсепторов в каждом сервисе. Все авторизованные
///    запросы должны идти через [I.dio].
///
/// Замечания по дизайну:
///  - Для самого `/refresh-token` используется отдельный `_refreshDio`
///    без интерсептора — иначе 401 на refresh-эндпоинте ушёл бы в
///    рекурсивный refresh.
///  - На запросах без авторизации (логин/верификация кода) ставьте
///    `Options(extra: {ApiClient.kSkipAuth: true})` — токен не подставится
///    и 401 не вызовет refresh.
class ApiClient {
  ApiClient._() {
    dio = Dio(
      BaseOptions(
        baseUrl: ApiConfig.baseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 60),
        sendTimeout: const Duration(seconds: 60),
        // 4xx не превращаем в DioException — статусы обрабатываем сами.
        validateStatus: (s) => s != null && s < 600,
      ),
    );

    _refreshDio = Dio(
      BaseOptions(
        baseUrl: ApiConfig.baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        validateStatus: (s) => s != null && s < 600,
      ),
    );

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: _onRequest,
        onResponse: _onResponse,
        onError: _onError,
      ),
    );
  }

  static final ApiClient I = ApiClient._();

  late final Dio dio;
  late final Dio _refreshDio;
  PackageInfo? _packageInfo;
  Future<PackageInfo>? _packageInfoFuture;

  /// Опциональный hook на случай окончательного провала refresh
  /// (refresh-токен невалиден / истёк). Намеренно НЕ дёргается на сетевые
  /// ошибки — иначе один недоступный сервер = разлогин.
  void Function()? onRefreshFailed;

  /// Маркер «не подставлять токен и не пытаться refresh-ить на 401».
  static const String kSkipAuth = '_skipAuth';

  /// Внутренний маркер «этот запрос уже один раз ретраили после refresh» —
  /// повторно не пробуем, отдаём 401 наверх.
  static const String _kRetried = '_retried';

  // ─────────────────────────────────────────────
  // Single-flight refresh
  // ─────────────────────────────────────────────
  Completer<bool>? _refreshing;

  /// Гарантирует, что в полёте только один refresh. Параллельные вызовы
  /// получают тот же [Future], что и первый — без дублирующих запросов
  /// к `/refresh-token`.
  Future<bool> ensureRefresh() {
    final existing = _refreshing;
    if (existing != null) return existing.future;
    final c = Completer<bool>();
    _refreshing = c;
    _doRefresh()
        .then(c.complete)
        .catchError((Object e, StackTrace st) {
          debugPrint('🔁 refresh threw: $e');
          if (!c.isCompleted) c.complete(false);
        })
        .whenComplete(() {
          _refreshing = null;
        });
    return c.future;
  }

  Future<bool> _doRefresh() async {
    final stored = await SecureStorageService.getRefreshToken();
    if (stored == null || stored.isEmpty) {
      debugPrint('🔁 refresh skipped: refresh-токен отсутствует');
      return false;
    }
    try {
      final r = await _refreshDio.post<dynamic>(
        '/refresh-token',
        data: {'refresh_token': stored},
        options: Options(contentType: Headers.jsonContentType),
      );
      if (r.statusCode == 200 && r.data is Map) {
        final m = r.data as Map;
        final newAccess = m['access_token'] as String?;
        final newRefresh = (m['refresh_token'] as String?) ?? stored;
        if (newAccess != null && newAccess.isNotEmpty) {
          final currentStored = await SecureStorageService.getRefreshToken();
          if (currentStored != stored) {
            debugPrint('🔁 refresh ignored: auth state changed during refresh');
            return false;
          }
          await SecureStorageService.saveTokens(newAccess, newRefresh);
          await SecureStorageService.updateActiveAccountTokens(
            newAccess,
            newRefresh,
          );
          debugPrint('🔁 refresh OK');
          return true;
        }
      }
      debugPrint('🔁 refresh failed: status=${r.statusCode}');
      return false;
    } catch (e) {
      debugPrint('🔁 refresh error: $e');
      return false;
    }
  }

  // ─────────────────────────────────────────────
  // Interceptor handlers
  // ─────────────────────────────────────────────
  Future<PackageInfo?> _getPackageInfo() async {
    final cached = _packageInfo;
    if (cached != null) return cached;
    final future = _packageInfoFuture ??= PackageInfo.fromPlatform();
    try {
      final info = await future;
      _packageInfo = info;
      return info;
    } catch (e) {
      debugPrint('App package info unavailable: $e');
      return null;
    } finally {
      _packageInfoFuture = null;
    }
  }

  Future<void> _onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final packageInfo = await _getPackageInfo();
    if (packageInfo != null) {
      options.headers['X-Nexus-App-Version'] = packageInfo.version;
      options.headers['X-Nexus-App-Build'] = packageInfo.buildNumber;
    }
    final platform = kIsWeb ? 'web' : defaultTargetPlatform.name;
    options.headers['X-Nexus-Client-Platform'] = platform;
    options.headers['X-Nexus-Platform'] = platform;
    if (options.extra[kSkipAuth] != true) {
      try {
        final token = await SecureStorageService.getAccessToken();
        if (token != null && token.isNotEmpty) {
          options.headers['Authorization'] = 'Bearer $token';
        }
      } catch (e) {
        debugPrint('⚠️ ApiClient onRequest: $e');
      }
    }
    handler.next(options);
  }

  Future<void> _onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) async {
    if (response.statusCode == 401 && _shouldRetry(response.requestOptions)) {
      final retried = await _retry(response.requestOptions);
      if (retried != null) {
        handler.resolve(retried);
        return;
      }
    }
    handler.next(response);
  }

  Future<void> _onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    // С validateStatus<600 401 обычно идёт в onResponse; обработка тут —
    // на случай, если конкретный запрос переопределил validateStatus.
    if (err.response?.statusCode == 401 && _shouldRetry(err.requestOptions)) {
      final retried = await _retry(err.requestOptions);
      if (retried != null) {
        handler.resolve(retried);
        return;
      }
    }
    handler.next(err);
  }

  bool _shouldRetry(RequestOptions opts) =>
      opts.extra[kSkipAuth] != true && opts.extra[_kRetried] != true;

  Future<Response<dynamic>?> _retry(RequestOptions opts) async {
    final ok = await ensureRefresh();
    if (!ok) {
      onRefreshFailed?.call();
      return null;
    }
    final newToken = await SecureStorageService.getAccessToken();
    if (newToken == null || newToken.isEmpty) return null;
    opts.extra[_kRetried] = true;
    opts.headers['Authorization'] = 'Bearer $newToken';
    try {
      return await dio.fetch<dynamic>(opts);
    } catch (e) {
      debugPrint('⚠️ retry after refresh failed: $e');
      return null;
    }
  }
}
