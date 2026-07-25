import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/recording/unified_recorder_models.dart';
import '../data/one_time_encrypted_asset_uploader.dart';
import '../data/one_time_note_secure_store.dart';
import '../domain/one_time_recorded_note_models.dart';
import '../presentation/one_time_recorded_note_viewers.dart';

const String _oneTimeNativeChannelName = 'com.nexus/one_time_media';
const String _oneTimeNativeEventChannelName = 'com.nexus/one_time_media/events';
const String _oneTimeRendererViewType = 'com.nexus/one_time_media/renderer';

final class _OneTimeNativeChannels {
  _OneTimeNativeChannels._();

  static const MethodChannel method = MethodChannel(_oneTimeNativeChannelName);
  static final Stream<Object?> events = const EventChannel(
    _oneTimeNativeEventChannelName,
  ).receiveBroadcastStream().asBroadcastStream();
}

/// Production iOS renderer builder. The platform view receives only an opaque
/// protected-resource id and the media kind; no clear path, URL, playback key
/// or lease identifier crosses this boundary.
Widget nativeOneTimeMediaRendererBuilder(
  BuildContext context,
  OneTimeProtectedMediaResource resource,
  OneTimePlaybackCallbacks callbacks,
) => NativeOneTimeMediaRenderer(resource: resource, callbacks: callbacks);

class NativeOneTimeMediaRenderer extends StatefulWidget {
  const NativeOneTimeMediaRenderer({
    super.key,
    required this.resource,
    required this.callbacks,
    this.methodChannel = _OneTimeNativeChannels.method,
    this.events,
  });

  final OneTimeProtectedMediaResource resource;
  final OneTimePlaybackCallbacks callbacks;
  final MethodChannel methodChannel;

  /// Injectable only for focused tests. Production uses the single native
  /// event channel shared by renderers and encrypted uploads.
  final Stream<Object?>? events;

  @override
  State<NativeOneTimeMediaRenderer> createState() =>
      _NativeOneTimeMediaRendererState();
}

class _NativeOneTimeMediaRendererState extends State<NativeOneTimeMediaRenderer>
    with WidgetsBindingObserver {
  StreamSubscription<Object?>? _subscription;
  int? _viewId;
  bool _firstRenderReceived = false;
  bool _terminal = false;
  bool _stopSent = false;

  Stream<Object?> get _events => widget.events ?? _OneTimeNativeChannels.events;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = _events.listen(
      _handleEvent,
      onError: (_) => unawaited(_failClosed()),
    );
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_failClosed());
      });
    }
  }

  @override
  void didUpdateWidget(covariant NativeOneTimeMediaRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resource.opaqueId == widget.resource.opaqueId &&
        oldWidget.resource.kind == widget.resource.kind) {
      return;
    }
    unawaited(_terminateNative('resource_changed'));
    _terminal = true;
    unawaited(
      _firstRenderReceived
          ? widget.callbacks.failedAfterStart()
          : widget.callbacks.abortBeforePlayback(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_terminal) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _terminal = true;
      unawaited(_terminateNative('application_backgrounded'));
      unawaited(widget.callbacks.applicationBackgrounded());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _terminal = true;
    unawaited(_terminateNative('widget_disposed'));
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  Future<void> _platformViewCreated(int viewId) async {
    if (_terminal) return;
    _viewId = viewId;
    try {
      await widget.methodChannel.invokeMethod<void>(
        'startRenderer',
        <String, Object?>{'viewId': viewId},
      );
    } on Object {
      await _failClosed();
    }
  }

  void _handleEvent(Object? raw) {
    if (_terminal || raw is! Map) return;
    final event = <String, Object?>{};
    for (final entry in raw.entries) {
      if (entry.key is String) event[entry.key as String] = entry.value;
    }
    if (event['scope'] != 'renderer' ||
        event['viewId'] is! num ||
        (event['viewId'] as num).toInt() != _viewId) {
      return;
    }
    switch (event['type']) {
      case 'firstAudioSample':
        if (widget.resource.kind != RecordedNoteKind.voice ||
            _firstRenderReceived) {
          return;
        }
        _firstRenderReceived = true;
        unawaited(
          widget.callbacks.reportFirstAudioSample().catchError((_) {
            return _failClosedAfterStart();
          }),
        );
      case 'firstVideoFrame':
        if (widget.resource.kind != RecordedNoteKind.videoNote ||
            _firstRenderReceived) {
          return;
        }
        _firstRenderReceived = true;
        unawaited(
          widget.callbacks.reportFirstVideoFrame().catchError((_) {
            return _failClosedAfterStart();
          }),
        );
      case 'remaining':
        if (!_firstRenderReceived) return;
        final rawMilliseconds = event['remainingMs'];
        if (rawMilliseconds is num && rawMilliseconds.isFinite) {
          widget.callbacks.reportRemaining(
            Duration(milliseconds: rawMilliseconds.toInt().clamp(0, 86400000)),
          );
        }
      case 'completed':
        _terminal = true;
        if (_firstRenderReceived) {
          unawaited(widget.callbacks.completed());
        } else {
          unawaited(widget.callbacks.abortBeforePlayback());
        }
      case 'interrupted':
        _terminal = true;
        unawaited(widget.callbacks.interrupted());
      case 'backgrounded':
        _terminal = true;
        unawaited(widget.callbacks.applicationBackgrounded());
      case 'failed' || 'surface_detached' || 'plugin_disposed':
        _terminal = true;
        if (_firstRenderReceived || event['started'] == true) {
          unawaited(widget.callbacks.failedAfterStart());
        } else {
          unawaited(widget.callbacks.abortBeforePlayback());
        }
    }
  }

  Future<void> _failClosedAfterStart() async {
    if (_terminal) return;
    _terminal = true;
    await _terminateNative('playback_start_unconfirmed');
    await widget.callbacks.failedAfterStart();
  }

  Future<void> _failClosed() async {
    if (_terminal) return;
    _terminal = true;
    await _terminateNative('renderer_unavailable');
    await widget.callbacks.abortBeforePlayback();
  }

  Future<void> _terminateNative(String reason) async {
    if (_stopSent) return;
    _stopSent = true;
    final viewId = _viewId;
    if (viewId == null) return;
    try {
      await widget.methodChannel.invokeMethod<void>(
        'stopRenderer',
        <String, Object?>{'viewId': viewId, 'reason': reason},
      );
    } on Object {
      // The coordinator still revokes the lease key and protected store entry.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return const SizedBox.expand();
    }
    return UiKitView(
      viewType: _oneTimeRendererViewType,
      creationParams: oneTimeRendererCreationParameters(widget.resource),
      creationParamsCodec: const StandardMessageCodec(),
      onPlatformViewCreated: (viewId) =>
          unawaited(_platformViewCreated(viewId)),
    );
  }
}

/// Visible for contract tests and host diagnostics. It deliberately cannot
/// reveal a filesystem path because [OneTimeProtectedMediaResource] does not
/// expose one.
@visibleForTesting
Map<String, Object?> oneTimeRendererCreationParameters(
  OneTimeProtectedMediaResource resource,
) => <String, Object?>{
  'resourceId': resource.opaqueId,
  'kind': switch (resource.kind) {
    RecordedNoteKind.voice => 'voice',
    RecordedNoteKind.videoNote => 'videoNote',
  },
};

typedef OneTimeUploadTokenFactory = String Function();

/// Production streaming uploader backed by URLSession `uploadTask(fromFile:)`.
/// The native side resolves [encryptedFile] from the protected registry and
/// returns only verified receipt metadata.
final class NativeOneTimeEncryptedAssetUploader
    implements OneTimeEncryptedAssetUploader {
  NativeOneTimeEncryptedAssetUploader({
    MethodChannel methodChannel = _OneTimeNativeChannels.method,
    Stream<Object?>? events,
    OneTimeUploadTokenFactory? tokenFactory,
  }) : _methodChannel = methodChannel,
       _events = events ?? _OneTimeNativeChannels.events,
       _tokenFactory = tokenFactory ?? _secureUploadToken;

  final MethodChannel _methodChannel;
  final Stream<Object?> _events;
  final OneTimeUploadTokenFactory _tokenFactory;

  @override
  Future<OneTimeEncryptedAssetUploadReceipt> upload({
    required OneTimeNoteUploadSession session,
    required OneTimeNoteFileHandle encryptedFile,
    required OneTimeUploadProgress onProgress,
  }) async {
    if (session.expiresAt.isBefore(DateTime.now().toUtc())) {
      throw const OneTimeNoteError('upload_session_expired');
    }
    final token = _tokenFactory();
    var lastProgress = 0.0;
    late final StreamSubscription<Object?> subscription;
    subscription = _events.listen((raw) {
      if (raw is! Map) return;
      final scope = raw['scope'];
      final eventToken = raw['uploadToken'];
      final value = raw['progress'];
      if (scope != 'upload' || eventToken != token || value is! num) return;
      final next = value.toDouble().clamp(0.0, 1.0);
      if (!next.isFinite || next < lastProgress) return;
      lastProgress = next;
      onProgress(next);
    });
    try {
      final raw = await _methodChannel.invokeMethod<Object?>(
        'uploadEncryptedAsset',
        <String, Object?>{
          'uploadToken': token,
          'resourceId': encryptedFile.opaqueId,
          'uploadUrl': session.uploadUrl.toString(),
          'requiredHeaders': session.requiredHeaders,
          'expiresAtEpochMs': session.expiresAt.toUtc().millisecondsSinceEpoch,
          'maxBytes': session.maxBytes,
        },
      );
      final receipt = _strictReceipt(raw);
      if (lastProgress < 1) onProgress(1);
      return receipt;
    } on MissingPluginException {
      throw const OneTimeNoteError('native_encrypted_upload_unavailable');
    } on PlatformException catch (error) {
      throw OneTimeNoteError(_safeNativeUploadCode(error.code));
    } finally {
      await subscription.cancel();
    }
  }

  OneTimeEncryptedAssetUploadReceipt _strictReceipt(Object? raw) {
    if (raw is! Map) {
      throw const OneTimeNoteError('invalid_encrypted_upload_receipt');
    }
    final assetId = raw['assetId'];
    final byteCount = raw['byteCount'];
    final digest = raw['ciphertextSha256'];
    if (assetId is! String ||
        assetId.trim().isEmpty ||
        byteCount is! num ||
        byteCount.toInt() <= 0 ||
        digest is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const OneTimeNoteError('invalid_encrypted_upload_receipt');
    }
    return OneTimeEncryptedAssetUploadReceipt(
      assetId: assetId,
      byteCount: byteCount.toInt(),
      ciphertextSha256: digest,
    );
  }

  static String _safeNativeUploadCode(String raw) => switch (raw) {
    'upload_session_expired' ||
    'encrypted_asset_too_large' ||
    'encrypted_asset_integrity_failed' ||
    'encrypted_upload_network_failed' ||
    'encrypted_upload_rejected' ||
    'invalid_encrypted_upload_receipt' ||
    'protected_resource_unavailable' => raw,
    _ => 'native_encrypted_upload_failed',
  };

  static String _secureUploadToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(18, (_) => random.nextInt(256));
    return bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  }
}
