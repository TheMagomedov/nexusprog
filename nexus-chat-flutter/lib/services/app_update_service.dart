import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/locale_utils.dart';
import 'api_config.dart';
import 'app_lock_service.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.build,
    required this.apkUrl,
    required this.sha256,
    required this.force,
    this.changelog = const <String>[],
    this.sizeBytes,
    this.minBuild,
  });

  final String version;
  final int build;
  final String apkUrl;
  final String sha256;
  final bool force;
  final List<String> changelog;
  final int? sizeBytes;
  final int? minBuild;
}

class AppUpdateService {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();

  static const MethodChannel _channel = MethodChannel(
    'com.nexus.nexus_chat/update',
  );
  static const String _versionUrl = String.fromEnvironment(
    'UPDATE_VERSION_URL',
    defaultValue: 'https://app.nexus-corp.ru/app/version.json',
  );
  static const String _domainVersionUrl =
      'https://app.nexus-corp.ru/app/version.json';
  static const String _lastPromptBuildKey = 'update_last_prompt_build';
  static const String _lastPromptAtKey = 'update_last_prompt_at';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 12),
      responseType: ResponseType.json,
      validateStatus: (status) =>
          status != null && status >= 200 && status < 300,
    ),
  );

  bool _checking = false;
  bool _promptVisible = false;

  bool get _supportsApkUpdates => !kIsWeb && Platform.isAndroid;

  Future<AppUpdateInfo?> checkForUpdate() async {
    if (!_supportsApkUpdates) return null;

    final current = await PackageInfo.fromPlatform();
    final currentBuild = int.tryParse(current.buildNumber) ?? 0;
    final data = await _fetchUpdateManifest();
    final latestBuild = _asInt(
      data['versionCode'] ?? data['build'] ?? data['buildNumber'],
    );
    final minBuild = _asInt(
      data['minVersionCode'] ?? data['minBuild'] ?? data['minimumBuild'],
    );
    final version = data['version']?.toString().trim();
    final apkUrl = data['apkUrl'] ?? data['apk_url'] ?? data['url'];

    if (latestBuild == null || version == null || version.isEmpty) {
      throw const FormatException('Invalid update manifest');
    }
    if (apkUrl == null || apkUrl.toString().trim().isEmpty) {
      throw const FormatException('Update APK URL is missing');
    }
    final updateRequired = minBuild != null && currentBuild < minBuild;
    if (latestBuild <= currentBuild && !updateRequired) return null;

    final sha256 = data['sha256']?.toString().trim().toLowerCase();
    if (sha256 == null || !RegExp(r'^[a-f0-9]{64}$').hasMatch(sha256)) {
      throw const FormatException('Update SHA256 is missing or invalid');
    }

    return AppUpdateInfo(
      version: version,
      build: latestBuild,
      apkUrl: _absoluteUpdateUrl(apkUrl.toString().trim()),
      sha256: sha256,
      force:
          data['force'] == true || data['required'] == true || updateRequired,
      changelog: _asStringList(data['changelog'] ?? data['changes']),
      sizeBytes: _asInt(data['sizeBytes'] ?? data['size']),
      minBuild: minBuild,
    );
  }

  Future<void> checkAndPrompt(
    BuildContext context, {
    bool manual = false,
    bool ignoreAutoPromptCooldown = false,
  }) async {
    if (!_supportsApkUpdates) return;
    if (_checking || _promptVisible) return;
    if (AppLockService.isLockVisible) return;
    _checking = true;
    try {
      final info = await checkForUpdate();
      if (!context.mounted) return;
      if (AppLockService.isLockVisible) return;
      if (info == null) {
        if (manual) {
          _showSnackBar(
            context,
            tr(
              context,
              'У вас уже установлена последняя версия',
              'You already have the latest version',
            ),
            icon: Icons.check_circle_rounded,
            color: Colors.green,
          );
        }
        return;
      }
      if (!manual) {
        if (ignoreAutoPromptCooldown) {
          await _rememberAutoPrompt(info);
        } else if (!await _shouldShowAutoPrompt(info)) {
          return;
        }
      }
      if (!context.mounted) return;
      if (!manual && info.force) {
        await downloadAndInstall(context, info);
        return;
      }
      await _showUpdateDialogClean(context, info, manual: manual);
    } catch (e) {
      if (manual && context.mounted) {
        _showSnackBar(
          context,
          _friendlyUpdateError(context, e, checking: true),
          icon: Icons.error_outline_rounded,
          color: Colors.red,
        );
      }
      debugPrint('App update check failed: $e');
    } finally {
      _checking = false;
    }
  }

  Future<void> downloadAndInstall(
    BuildContext context,
    AppUpdateInfo info,
  ) async {
    if (!_supportsApkUpdates) return;
    final progress = ValueNotifier<double?>(null);
    BuildContext? dialogContext;
    var progressDisposed = false;
    void closeProgressDialog() {
      if (dialogContext?.mounted == true) {
        Navigator.of(dialogContext!, rootNavigator: true).pop();
      }
      if (!progressDisposed) {
        progress.dispose();
        progressDisposed = true;
      }
    }

    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          dialogContext = ctx;
          return _DownloadProgressDialogClean(progress: progress, info: info);
        },
      ),
    );

    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/nexus_chat_update_${info.build}.apk');
      await _dio.download(
        info.apkUrl,
        file.path,
        deleteOnError: true,
        options: Options(responseType: ResponseType.bytes),
        onReceiveProgress: (received, total) {
          if (total > 0) {
            progress.value = received / total;
          }
        },
      );
      await _verifyDownloadedApk(file, info.sha256);
      closeProgressDialog();
      if (!context.mounted) return;
      await _installApk(context, file.path);
    } catch (e) {
      closeProgressDialog();
      if (!context.mounted) return;
      if (e is PlatformException && e.code == 'install_permission_required') {
        await _showInstallPermissionDialog(context);
        return;
      }
      _showSnackBar(
        context,
        _friendlyUpdateError(context, e, checking: false),
        icon: Icons.error_outline_rounded,
        color: Colors.red,
      );
    }
  }

  // ignore: unused_element
  Future<void> _showUpdateDialog(
    BuildContext context,
    AppUpdateInfo info, {
    required bool manual,
  }) async {
    _promptVisible = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: !info.force,
        builder: (ctx) {
          final theme = Theme.of(ctx);
          final isDark = theme.brightness == Brightness.dark;
          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Text(tr(ctx, 'Доступно обновление', 'Update available')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nexus Chat ${info.version} (${info.build})',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (info.sizeBytes != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    '${tr(ctx, 'Размер', 'Size')}: ${_formatBytes(info.sizeBytes!)}',
                    style: TextStyle(
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  tr(
                    ctx,
                    'Исправлены ошибки и улучшена стабильность.',
                    'Bug fixes and stability improvements.',
                  ),
                ),
              ],
            ),
            actions: [
              if (!info.force)
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(
                    manual
                        ? tr(ctx, 'Закрыть', 'Close')
                        : tr(ctx, 'Позже', 'Later'),
                  ),
                ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.system_update_alt_rounded),
                label: Text(tr(ctx, 'Обновить', 'Update')),
              ),
            ],
          );
        },
      );
      if (!context.mounted) return;
      if (accepted == true) {
        await downloadAndInstall(context, info);
      }
    } finally {
      _promptVisible = false;
    }
  }

  Future<void> _showUpdateDialogClean(
    BuildContext context,
    AppUpdateInfo info, {
    required bool manual,
  }) async {
    _promptVisible = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: !info.force,
        builder: (ctx) {
          final theme = Theme.of(ctx);
          final isDark = theme.brightness == Brightness.dark;
          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            title: Text(tr(ctx, 'Доступно обновление', 'Update available')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nexus Chat ${info.version}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (info.sizeBytes != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    '${tr(ctx, 'Размер', 'Size')}: ${_formatBytes(info.sizeBytes!)}',
                    style: TextStyle(
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  tr(
                    ctx,
                    'Исправлены ошибки и улучшена стабильность.',
                    'Bugs fixed and stability improved.',
                  ),
                ),
              ],
            ),
            actions: [
              if (!info.force)
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(
                    manual
                        ? tr(ctx, 'Закрыть', 'Close')
                        : tr(ctx, 'Позже', 'Later'),
                  ),
                ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.system_update_alt_rounded),
                label: Text(tr(ctx, 'Обновить', 'Update')),
              ),
            ],
          );
        },
      );
      if (!context.mounted) return;
      if (accepted == true) {
        await downloadAndInstall(context, info);
      }
    } finally {
      _promptVisible = false;
    }
  }

  Future<void> _installApk(BuildContext context, String path) async {
    if (!_supportsApkUpdates) return;
    try {
      await _channel.invokeMethod<bool>('installApk', {'path': path});
    } on PlatformException catch (e) {
      if (e.code == 'install_permission_required') rethrow;
      if (!context.mounted) return;
      _showSnackBar(
        context,
        '${tr(context, 'Android не открыл установщик', 'Android could not open the installer')}: ${e.message ?? e.code}',
        icon: Icons.error_outline_rounded,
        color: Colors.red,
      );
    }
  }

  Future<void> _verifyDownloadedApk(File file, String expectedSha256) async {
    final actual = (await crypto.sha256.bind(file.openRead()).first)
        .toString()
        .toLowerCase();
    if (actual == expectedSha256) return;
    try {
      await file.delete();
    } catch (_) {
      // Best effort cleanup; the important part is refusing installation.
    }
    throw const FormatException('Downloaded update SHA256 mismatch');
  }

  Future<void> _showInstallPermissionDialog(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, 'Разрешите установку', 'Allow installation')),
        content: Text(
          tr(
            ctx,
            'Android открыл настройки установки из этого источника. Включите разрешение для Nexus Chat, вернитесь в приложение и нажмите обновление еще раз.',
            'Android opened the install-from-this-source settings. Allow Nexus Chat, return to the app, and start the update again.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(ctx, 'Понятно', 'OK')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(ctx, 'Открыть настройки', 'Open settings')),
          ),
        ],
      ),
    );
    if (result == true) {
      await _channel.invokeMethod<bool>('openInstallPermissionSettings');
    }
  }

  Future<bool> _shouldShowAutoPrompt(AppUpdateInfo info) async {
    if (info.force) return true;
    final prefs = await SharedPreferences.getInstance();
    final lastBuild = prefs.getInt(_lastPromptBuildKey);
    final lastAt = prefs.getInt(_lastPromptAtKey) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (lastBuild == info.build &&
        now - lastAt < const Duration(hours: 12).inMilliseconds) {
      return false;
    }
    await _rememberAutoPrompt(info);
    return true;
  }

  Future<void> _rememberAutoPrompt(AppUpdateInfo info) async {
    if (info.force) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastPromptBuildKey, info.build);
    await prefs.setInt(_lastPromptAtKey, DateTime.now().millisecondsSinceEpoch);
  }

  Future<Map<String, dynamic>> _fetchUpdateManifest() async {
    Object? lastError;
    for (final uri in _candidateVersionUris()) {
      try {
        final response = await _dio.getUri<dynamic>(
          uri,
          options: Options(headers: const {'Cache-Control': 'no-cache'}),
        );
        return _asMap(response.data);
      } catch (e) {
        lastError = e;
        debugPrint('App update manifest failed at $uri: $e');
      }
    }
    throw AppUpdateNetworkException(lastError);
  }

  List<Uri> _candidateVersionUris() {
    final now = DateTime.now().millisecondsSinceEpoch.toString();
    final seen = <String>{};
    final result = <Uri>[];
    for (final raw in const <String>[_versionUrl, _domainVersionUrl]) {
      final value = raw.trim();
      if (value.isEmpty || !seen.add(value)) continue;
      final uri = Uri.parse(value);
      result.add(
        uri.replace(
          queryParameters: <String, String>{...uri.queryParameters, 't': now},
        ),
      );
    }
    return result;
  }

  Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((key, val) => MapEntry(key.toString(), val));
    }
    if (value is String) {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        return decoded.map((key, val) => MapEntry(key.toString(), val));
      }
    }
    throw const FormatException('Invalid update manifest');
  }

  int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  List<String> _asStringList(dynamic value) {
    if (value is List) {
      return value
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .toList(growable: false);
    }
    if (value is String && value.trim().isNotEmpty) {
      return value
          .split('\n')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList(growable: false);
    }
    return const <String>[];
  }

  String _absoluteUpdateUrl(String url) {
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    final base = Uri.parse(ApiConfig.baseUrl);
    final port = base.hasPort ? ':${base.port}' : '';
    final origin = '${base.scheme}://${base.host}$port';
    return url.startsWith('/') ? '$origin$url' : '$origin/$url';
  }

  String _friendlyUpdateError(
    BuildContext context,
    Object error, {
    required bool checking,
  }) {
    final prefix = checking
        ? tr(
            context,
            'Не удалось проверить обновление.',
            'Could not check for updates.',
          )
        : tr(
            context,
            'Не удалось скачать или установить обновление.',
            'Could not download or install the update.',
          );
    final root = error is AppUpdateNetworkException && error.cause != null
        ? error.cause!
        : error;

    if (root is DioException ||
        root is TimeoutException ||
        root is SocketException ||
        root is HttpException) {
      return '$prefix ${tr(context, 'Проверьте интернет или VPN и попробуйте снова.', 'Check your internet connection or VPN and try again.')}';
    }
    if (root is FormatException) {
      return '$prefix ${tr(context, 'Сервер обновлений вернул некорректные данные.', 'The update server returned invalid data.')}';
    }
    if (root is PlatformException &&
        root.code == 'install_permission_required') {
      return tr(
        context,
        'Разрешите установку приложений из этого источника и повторите обновление.',
        'Allow installing apps from this source and try updating again.',
      );
    }
    return prefix;
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    return '${mb.toStringAsFixed(1)} MB';
  }

  void _showSnackBar(
    BuildContext context,
    String message, {
    IconData? icon,
    Color? color,
  }) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 8),
            ],
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: color ?? Colors.black87,
      ),
    );
  }
}

class AppUpdateNetworkException implements Exception {
  const AppUpdateNetworkException(this.cause);

  final Object? cause;

  @override
  String toString() => 'AppUpdateNetworkException($cause)';
}

// ignore: unused_element
class _DownloadProgressDialog extends StatelessWidget {
  const _DownloadProgressDialog({required this.progress, required this.info});

  final ValueListenable<double?> progress;
  final AppUpdateInfo info;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr(context, 'Загрузка обновления', 'Downloading update')),
      content: ValueListenableBuilder<double?>(
        valueListenable: progress,
        builder: (context, value, _) {
          final percent = value == null ? null : (value * 100).clamp(0, 100);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${tr(context, 'Версия', 'Version')} ${info.version}'),
              const SizedBox(height: 14),
              LinearProgressIndicator(value: value),
              const SizedBox(height: 8),
              Text(
                percent == null
                    ? tr(context, 'Подключение...', 'Connecting...')
                    : '${percent.toStringAsFixed(0)}%',
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DownloadProgressDialogClean extends StatelessWidget {
  const _DownloadProgressDialogClean({
    required this.progress,
    required this.info,
  });

  final ValueListenable<double?> progress;
  final AppUpdateInfo info;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr(context, 'Загрузка обновления', 'Downloading update')),
      content: ValueListenableBuilder<double?>(
        valueListenable: progress,
        builder: (context, value, _) {
          final percent = value == null ? null : (value * 100).clamp(0, 100);
          final sizeText = info.sizeBytes == null
              ? null
              : AppUpdateService.instance._formatBytes(info.sizeBytes!);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${tr(context, 'Версия', 'Version')} ${info.version}'),
              if (sizeText != null) ...[
                const SizedBox(height: 4),
                Text(
                  '${tr(context, 'Размер', 'Size')}: $sizeText',
                  style: TextStyle(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white60
                        : Colors.black54,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              LinearProgressIndicator(value: value),
              const SizedBox(height: 8),
              Text(
                percent == null
                    ? tr(context, 'Подключение...', 'Connecting...')
                    : '${tr(context, 'Скачано', 'Downloaded')} ${percent.toStringAsFixed(0)}%',
              ),
            ],
          );
        },
      ),
    );
  }
}
