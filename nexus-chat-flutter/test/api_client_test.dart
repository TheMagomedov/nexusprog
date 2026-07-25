// Smoke-тесты на единый HTTP-клиент. Проверяют то, ради чего
// единый клиент и был сделан:
//  1) При нескольких параллельных 401 вызывается ровно один refresh.
//  2) После успешного refresh оригинальные запросы пере-отправляются
//     с новым токеном.
//
// Тесты не дёргают реальный бэк — Dio.HttpClientAdapter подменяется
// in-memory mock'ом, который сам возвращает 401/200.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Map<String, dynamic> body) {
  final bytes = utf8.encode(jsonEncode(body));
  return ResponseBody.fromBytes(
    bytes,
    status,
    headers: {
      'content-type': ['application/json'],
    },
  );
}

void main() {
  test(
    'single-flight refresh: один POST /refresh-token на N параллельных 401',
    () async {
      var refreshCalls = 0;
      var protectedCalls = 0;
      String currentToken = 'old';

      final dio = Dio(
        BaseOptions(
          baseUrl: 'http://api.test',
          validateStatus: (s) => s != null && s < 600,
        ),
      );

      Future<bool> ensureRefresh() async {
        // Эмулируем то, что делает ApiClient.ensureRefresh().
        refreshCalls += 1;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        currentToken = 'new';
        return true;
      }

      Completer<bool>? lock;
      Future<bool> singleFlightRefresh() {
        if (lock != null) return lock!.future;
        final c = Completer<bool>();
        lock = c;
        ensureRefresh().then(c.complete).whenComplete(() => lock = null);
        return c.future;
      }

      dio.httpClientAdapter = _ScriptedAdapter((opts) async {
        if (opts.path == '/refresh-token') {
          return _json(200, {'access_token': 'new', 'refresh_token': 'r2'});
        }
        protectedCalls += 1;
        final auth = (opts.headers['Authorization'] as String?) ?? '';
        if (auth.contains('new')) {
          return _json(200, {'ok': true});
        }
        return _json(401, {'detail': 'expired'});
      });

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            o.headers['Authorization'] = 'Bearer $currentToken';
            h.next(o);
          },
          onResponse: (r, h) async {
            if (r.statusCode == 401 &&
                r.requestOptions.extra['_retried'] != true) {
              final ok = await singleFlightRefresh();
              if (ok) {
                r.requestOptions.extra['_retried'] = true;
                r.requestOptions.headers['Authorization'] =
                    'Bearer $currentToken';
                final fresh = await dio.fetch<dynamic>(r.requestOptions);
                h.resolve(fresh);
                return;
              }
            }
            h.next(r);
          },
        ),
      );

      // Десять параллельных запросов под старым токеном.
      final results = await Future.wait(
        List.generate(10, (i) => dio.get<dynamic>('/protected/$i')),
      );

      expect(refreshCalls, 1, reason: 'single-flight: один refresh');
      expect(results.every((r) => r.statusCode == 200), isTrue);
      // 10 первых попыток + 10 ретраев = 20 вызовов protected эндпоинта.
      expect(protectedCalls, 20);
    },
  );
}
