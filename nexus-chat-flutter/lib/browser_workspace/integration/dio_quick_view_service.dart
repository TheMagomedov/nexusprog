import 'dart:io';

import 'package:dio/dio.dart';

import '../domain/quick_view_models.dart';
import '../quick_view/extraction_pipeline.dart';
import '../security/browser_security_coordinator.dart';

/// Versioned backend routes kept in one place so deployments can migrate
/// without changing the reader domain layer.
class QuickViewApiRoutes {
  const QuickViewApiRoutes({
    this.eligibility = '/browser/quick-view/eligibility',
    this.article = '/browser/quick-view/article',
    this.reportIssue = '/browser/quick-view/report',
  });

  final String eligibility;
  final String article;
  final String reportIssue;
}

class QuickViewServiceException implements Exception {
  const QuickViewServiceException(this.code, {this.retryable = false});

  final String code;
  final bool retryable;

  @override
  String toString() => 'QuickViewServiceException($code)';
}

/// Production server-template client.
///
/// The full URL is sent only to the Quick View API and is marked sensitive so
/// application logging interceptors can redact it. Private/authenticated pages
/// never reach this service: [QuickViewExtractionClient] routes those through
/// the isolated local WebKit extractor, and this class enforces the public URL
/// boundary again as defense in depth.
class DioQuickViewService implements QuickViewService {
  const DioQuickViewService({
    required Dio dio,
    required BrowserSecurityCoordinator security,
    this.routes = const QuickViewApiRoutes(),
  }) : _dio = dio,
       _security = security;

  final Dio _dio;
  final BrowserSecurityCoordinator _security;
  final QuickViewApiRoutes routes;

  static const Map<String, Object?> _sensitiveExtra = <String, Object?>{
    'nexus_sensitive_url': true,
    'nexus_disable_logging': true,
  };

  @override
  Future<QuickViewEligibility> eligibility(Uri url) async {
    _requirePublic(url);
    final response = await _dio.get<Object?>(
      routes.eligibility,
      queryParameters: <String, Object?>{'url': url.toString()},
      options: Options(extra: _sensitiveExtra),
    );
    final body = _successMap(response, operation: 'eligibility');
    final payload = _nestedMap(body, 'eligibility') ?? body;
    final status = _string(payload, const <String>['status', 'kind']);
    final score = _number(payload, const <String>['score']);
    final templateId = _string(payload, const <String>[
      'templateId',
      'template_id',
    ]);
    return switch (status) {
      'confirmed' => QuickViewEligibility.confirmed(templateId: templateId),
      'likely' => QuickViewEligibility.likely((score ?? 0.5).clamp(0, 1)),
      _ => QuickViewEligibility.unavailable(
        _unavailableReason(
          _string(payload, const <String>['reason', 'reason_code']),
        ),
      ),
    };
  }

  @override
  Future<QuickViewFetchResponse> fetchArticle(
    Uri url, {
    String? knownContentHash,
  }) async {
    _requirePublic(url);
    final response = await _dio.get<Object?>(
      routes.article,
      queryParameters: <String, Object?>{
        'url': url.toString(),
        if (knownContentHash?.trim().isNotEmpty == true)
          'known_content_hash': knownContentHash!.trim(),
      },
      options: Options(
        extra: _sensitiveExtra,
        headers: <String, Object?>{
          if (knownContentHash?.trim().isNotEmpty == true)
            'If-None-Match': knownContentHash!.trim(),
        },
        validateStatus: (status) =>
            status == 200 || status == 304 || (status != null && status >= 400),
      ),
    );
    if (response.statusCode == 304) {
      return QuickViewFetchResponse(
        article: null,
        notModified: true,
        etag: response.headers.value('etag'),
        lastModified: _httpDate(response.headers.value('last-modified')),
      );
    }
    final body = _successMap(response, operation: 'fetch');
    final rawArticle = _nestedMap(body, 'article') ?? body;
    final normalized = _normalizeArticle(rawArticle, fallbackUrl: url);
    final article = QuickViewArticle.fromJson(normalized);
    if (article.title.trim().isEmpty || article.blocks.isEmpty) {
      throw const QuickViewServiceException('invalid_article');
    }
    return QuickViewFetchResponse(
      article: article,
      notModified: false,
      etag:
          response.headers.value('etag') ??
          _string(body, const <String>['etag']),
      lastModified:
          _httpDate(response.headers.value('last-modified')) ??
          _date(body, const <String>['lastModified', 'last_modified']),
    );
  }

  @override
  Future<void> reportParsingIssue({
    required Uri url,
    required String parserVersion,
    required String issueCode,
  }) async {
    _requirePublic(url);
    final response = await _dio.post<Object?>(
      routes.reportIssue,
      data: <String, Object?>{
        'url': url.toString(),
        'parser_version': parserVersion.trim(),
        'issue_code': issueCode.trim(),
      },
      options: Options(extra: _sensitiveExtra),
    );
    _requireSuccess(response, operation: 'report');
  }

  void _requirePublic(Uri url) {
    final host = url.host.toLowerCase();
    final privateIpv6 =
        host == '::' ||
        host == '::1' ||
        host.startsWith('fc') ||
        host.startsWith('fd') ||
        host.startsWith('fe8') ||
        host.startsWith('fe9') ||
        host.startsWith('fea') ||
        host.startsWith('feb') ||
        host.startsWith('::ffff:127.') ||
        host.startsWith('::ffff:10.') ||
        host.startsWith('::ffff:192.168.');
    if (!_security.isPublicHttpUrl(url) || privateIpv6) {
      throw const QuickViewServiceException('private_url_rejected');
    }
  }

  Map<String, Object?> _successMap(
    Response<Object?> response, {
    required String operation,
  }) {
    _requireSuccess(response, operation: operation);
    final data = response.data;
    if (data is! Map<Object?, Object?>) {
      throw const QuickViewServiceException('invalid_response');
    }
    return _stringMap(data);
  }

  void _requireSuccess(
    Response<Object?> response, {
    required String operation,
  }) {
    final status = response.statusCode ?? 0;
    if (status >= 200 && status < 300) return;
    throw QuickViewServiceException(
      'quick_view_${operation}_failed',
      retryable: status == 408 || status == 429 || status >= 500,
    );
  }
}

Map<String, Object?> _normalizeArticle(
  Map<String, Object?> value, {
  required Uri fallbackUrl,
}) {
  Object? pick(List<String> keys) {
    for (final key in keys) {
      if (value[key] != null) return value[key];
    }
    return null;
  }

  final rawBlocks = pick(const <String>['blocks']);
  final blocks = rawBlocks is List<Object?>
      ? rawBlocks
            .whereType<Map<Object?, Object?>>()
            .map((block) => _normalizeBlock(_stringMap(block)))
            .toList(growable: false)
      : const <Map<String, Object?>>[];
  final rawHero = pick(const <String>['heroImage', 'hero_image']);
  return <String, Object?>{
    'canonicalUrl':
        pick(const <String>['canonicalUrl', 'canonical_url'])?.toString() ??
        fallbackUrl.toString(),
    'sourceUrl':
        pick(const <String>['sourceUrl', 'source_url'])?.toString() ??
        fallbackUrl.toString(),
    'siteName': pick(const <String>['siteName', 'site_name'])?.toString(),
    'title': pick(const <String>['title'])?.toString() ?? '',
    'subtitle': pick(const <String>['subtitle'])?.toString(),
    'author': pick(const <String>['author'])?.toString(),
    'publishedAt': pick(const <String>[
      'publishedAt',
      'published_at',
    ])?.toString(),
    'updatedAt': pick(const <String>['updatedAt', 'updated_at'])?.toString(),
    'readingTimeMinutes': pick(const <String>[
      'readingTimeMinutes',
      'reading_time_minutes',
    ]),
    'heroImage': rawHero is Map<Object?, Object?>
        ? _normalizeImage(_stringMap(rawHero))
        : null,
    'blocks': blocks,
    'contentHash':
        pick(const <String>['contentHash', 'content_hash'])?.toString() ?? '',
    'parserVersion':
        pick(const <String>['parserVersion', 'parser_version'])?.toString() ??
        '',
    'fetchedAt':
        pick(const <String>['fetchedAt', 'fetched_at'])?.toString() ??
        DateTime.now().toUtc().toIso8601String(),
  };
}

Map<String, Object?> _normalizeBlock(Map<String, Object?> value) {
  Object? pick(String camel, [String? snake]) =>
      value[camel] ?? (snake == null ? null : value[snake]);
  final rawText = value['text'];
  final rawImage = value['image'];
  final rawItems = value['items'];
  final rawRows = value['rows'];
  return <String, Object?>{
    'kind': value['kind']?.toString() ?? 'paragraph',
    'text': rawText is Map<Object?, Object?>
        ? _normalizeAttributedText(_stringMap(rawText))
        : rawText is String
        ? <String, Object?>{'text': rawText, 'links': const <Object?>[]}
        : null,
    'level': value['level'],
    'image': rawImage is Map<Object?, Object?>
        ? _normalizeImage(_stringMap(rawImage))
        : null,
    'caption': value['caption']?.toString(),
    'attribution': value['attribution']?.toString(),
    'ordered': value['ordered'],
    'items': rawItems is List<Object?>
        ? rawItems
              .map(
                (item) => item is Map<Object?, Object?>
                    ? _normalizeAttributedText(_stringMap(item))
                    : <String, Object?>{
                        'text': item?.toString() ?? '',
                        'links': const <Object?>[],
                      },
              )
              .toList(growable: false)
        : const <Object?>[],
    'language': value['language']?.toString(),
    'rows': rawRows is List<Object?>
        ? rawRows
              .whereType<List<Object?>>()
              .map(
                (row) => row
                    .map(
                      (cell) => cell is Map<Object?, Object?>
                          ? _normalizeAttributedText(_stringMap(cell))
                          : <String, Object?>{
                              'text': cell?.toString() ?? '',
                              'links': const <Object?>[],
                            },
                    )
                    .toList(growable: false),
              )
              .toList(growable: false)
        : const <Object?>[],
    'url': value['url']?.toString(),
    'title': value['title']?.toString(),
    if (pick('embeddedLink', 'embedded_link') != null)
      'embeddedLink': pick('embeddedLink', 'embedded_link'),
  };
}

Map<String, Object?> _normalizeAttributedText(Map<String, Object?> value) =>
    <String, Object?>{
      'text': value['text']?.toString() ?? '',
      'links': (value['links'] as List<Object?>? ?? const <Object?>[])
          .whereType<Map<Object?, Object?>>()
          .map((link) {
            final mapped = _stringMap(link);
            return <String, Object?>{
              'start': mapped['start'],
              'end': mapped['end'],
              'url': mapped['url']?.toString(),
            };
          })
          .toList(growable: false),
    };

Map<String, Object?> _normalizeImage(Map<String, Object?> value) =>
    <String, Object?>{
      'originalUrl':
          value['originalUrl']?.toString() ??
          value['original_url']?.toString() ??
          value['url']?.toString() ??
          'about:blank',
      'cachedIdentifier':
          value['cachedIdentifier']?.toString() ??
          value['cached_identifier']?.toString(),
      'width': value['width'],
      'height': value['height'],
      'altText': value['altText']?.toString() ?? value['alt_text']?.toString(),
      'caption': value['caption']?.toString(),
      'attribution': value['attribution']?.toString(),
    };

QuickViewUnavailableReason _unavailableReason(String? value) {
  return switch (value) {
    'authenticated' || 'authentication_required' =>
      QuickViewUnavailableReason.authenticationRequired,
    'paywall' ||
    'paywall_detected' => QuickViewUnavailableReason.paywallDetected,
    'unsupported_content_type' =>
      QuickViewUnavailableReason.unsupportedContentType,
    'private_page' => QuickViewUnavailableReason.privatePage,
    'unsafe_url' => QuickViewUnavailableReason.unsafeUrl,
    _ => QuickViewUnavailableReason.notAnArticle,
  };
}

Map<String, Object?> _stringMap(Map<Object?, Object?> value) =>
    value.map((key, value) => MapEntry('$key', value));

Map<String, Object?>? _nestedMap(Map<String, Object?> value, String key) {
  final nested = value[key];
  return nested is Map<Object?, Object?> ? _stringMap(nested) : null;
}

String? _string(Map<String, Object?> value, List<String> keys) {
  for (final key in keys) {
    final candidate = value[key]?.toString().trim();
    if (candidate?.isNotEmpty == true) return candidate;
  }
  return null;
}

double? _number(Map<String, Object?> value, List<String> keys) {
  for (final key in keys) {
    final candidate = value[key];
    if (candidate is num) return candidate.toDouble();
    if (candidate is String) {
      final parsed = double.tryParse(candidate);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

DateTime? _date(Map<String, Object?> value, List<String> keys) {
  final text = _string(value, keys);
  return text == null ? null : DateTime.tryParse(text);
}

DateTime? _httpDate(String? value) {
  if (value == null || value.isEmpty) return null;
  final iso = DateTime.tryParse(value);
  if (iso != null) return iso;
  try {
    return HttpDate.parse(value).toUtc();
  } on FormatException {
    return null;
  }
}
