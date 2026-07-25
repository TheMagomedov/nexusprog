// ignore_for_file: invalid_use_of_protected_member
part of 'chat_screen.dart';

class _PickedChatMedia {
  final File file;
  final String type;
  final String mimeType;
  final String? displayName;
  final int? sizeBytes;
  final bool isVideo;
  final MediaUploadQuality quality;
  final String caption;
  final MediaCaptionPlacement captionPlacement;
  final MediaSendPolicy sendPolicy;

  const _PickedChatMedia({
    required this.file,
    required this.type,
    required this.mimeType,
    this.displayName,
    this.sizeBytes,
    required this.isVideo,
    this.quality = MediaUploadQuality.balanced,
    this.caption = '',
    this.captionPlacement = MediaCaptionPlacement.below,
    this.sendPolicy = const MediaSendPolicy.normal(),
  });

  bool get viewOnce => sendPolicy.kind != MediaSendPolicyKind.normal;
  int? get viewOnceTtlSeconds => switch (sendPolicy.kind) {
    MediaSendPolicyKind.normal || MediaSendPolicyKind.viewOnce => null,
    MediaSendPolicyKind.timed => sendPolicy.seconds,
  };

  _PickedChatMedia withDraft(
    UnifiedMediaDraft draft, {
    required int index,
    required MediaUploadQuality quality,
  }) {
    final policy = draft.sendPolicy;
    return _PickedChatMedia(
      file: file,
      type: type,
      mimeType: mimeType,
      displayName: displayName,
      sizeBytes: sizeBytes,
      isVideo: isVideo,
      quality: quality,
      // A UnifiedMediaDraft owns one caption for the complete selection.
      // Until the server accepts an atomic album, only the leading transport
      // message carries it instead of duplicating it on every item.
      caption: index == 0 ? draft.captionDocument.plainText.trim() : '',
      captionPlacement: draft.captionPlacement,
      sendPolicy: policy,
    );
  }
}

class _MediaDraftSendSelection {
  const _MediaDraftSendSelection({required this.draft, required this.quality});

  final UnifiedMediaDraft draft;
  final MediaUploadQuality quality;

  MessageReference? get replyReference =>
      decodeMediaDraftReplyReference(draft.replyReference);
}

class _PickedImageDimensions {
  final int width;
  final int height;

  const _PickedImageDimensions(this.width, this.height);
}

class _HeaderParticipantAvatar extends StatelessWidget {
  final String? url;
  final String name;
  final double radius;
  final Color borderColor;

  const _HeaderParticipantAvatar({
    required this.url,
    required this.name,
    required this.radius,
    required this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(1.4),
      decoration: BoxDecoration(color: borderColor, shape: BoxShape.circle),
      child: Avatar(url: url, name: name, radius: radius),
    );
  }
}

extension _ChatScreenMediaActions on _ChatScreenState {
  Future<void> _startRecording() async {
    if (_isRecording || _recorder != null) return;
    try {
      _recorder = AudioRecorder();
      final hasPerm = await _recorder!.hasPermission();
      if (!hasPerm) {
        await _recorder!.dispose();
        _recorder = null;
        return;
      }
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder!.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );
      _recordingSeconds = 0;
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _recordingSeconds++);
      });
      if (mounted) setState(() => _isRecording = true);
      HapticFeedback.mediumImpact();
    } catch (e) {
      debugPrint('❌ _startRecording: $e');
      await _recorder?.dispose();
      _recorder = null;
    }
  }

  Future<void> _stopAndSendVoice() async {
    _recordingTimer?.cancel();
    final rec = _recorder;
    _recorder = null;
    // Сохраняем длительность до сброса state, чтобы передать её в attachment.
    final recordedSeconds = _recordingSeconds;
    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordingSeconds = 0;
      });
    }
    if (rec == null) return;
    try {
      final path = await rec.stop();
      await rec.dispose();
      if (path == null || path.isEmpty) return;
      _uploadAndSendFile(
        File(path),
        type: 'voice',
        mimeType: 'audio/m4a',
        duration: recordedSeconds > 0 ? recordedSeconds : null,
      );
    } catch (e) {
      debugPrint('❌ _stopAndSendVoice: $e');
    }
  }

  Future<void> _cancelRecording() async {
    _recordingTimer?.cancel();
    final rec = _recorder;
    _recorder = null;
    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordingSeconds = 0;
      });
    }
    try {
      await rec?.stop();
      await rec?.dispose();
    } catch (_) {}
    HapticFeedback.lightImpact();
  }

  String _formatRecordingTime(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ═══════════════════════════════════════════════════════════
  // 📷 PHOTO / VIDEO
  // ═══════════════════════════════════════════════════════════
  Future<void> _pickAndSendImage(ImageSource source) async {
    final picker = ImagePicker();
    if (source == ImageSource.gallery) {
      try {
        final picked = await picker.pickMultipleMedia(limit: 20);
        if (!mounted || picked.isEmpty) return;
        await _confirmAndSendPickedMedia(await _pickedMediaFromXFiles(picked));
      } catch (e) {
        debugPrint('❌ pickMultipleMedia: $e');
        if (mounted) {
          _showSnackBar(
            _isRu ? 'Не удалось открыть галерею' : 'Failed to open gallery',
            isError: true,
          );
        }
      }
      return;
    }

    final picked = await picker.pickImage(source: source);
    if (picked == null) return;
    if (!mounted) return;
    final media = _PickedChatMedia(
      file: File(picked.path),
      type: 'image',
      mimeType: 'image/jpeg',
      displayName: picked.name.isEmpty ? null : picked.name,
      isVideo: false,
    );
    final selection = await _confirmMediaBeforeSend(<_PickedChatMedia>[media]);
    if (!mounted) return;
    if (selection == null) return;
    _sendUnifiedMediaDraft(<_PickedChatMedia>[media], selection);
  }

  Future<void> _pickAndSendVideo() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['mp4', 'm4v', 'mov', 'webm'],
        allowMultiple: true,
        withData: false,
      );
    } catch (e) {
      debugPrint('❌ pick videos: $e');
      if (mounted) {
        _showSnackBar(
          _isRu ? 'Не удалось открыть видео' : 'Failed to open videos',
          isError: true,
        );
      }
      return;
    }
    if (!mounted || result == null || result.files.isEmpty) return;
    await _confirmAndSendPickedMedia(
      _pickedMediaFromPlatformFiles(result.files),
    );
  }

  Future<_MediaDraftSendSelection?> _confirmMediaBeforeSend(
    List<_PickedChatMedia> items, {
    MessageReference? replyReference,
  }) async {
    if (items.isEmpty ||
        items.any((item) => item.type != 'image' && item.type != 'video')) {
      return null;
    }
    if (!mounted) return null;
    final capabilities = _ephemeralCapabilitiesFor(items.length);
    final result = await Navigator.of(context).push<_MediaDraftSendSelection>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _MediaSendPreviewPage(
          items: items,
          chatId: widget.chat.id,
          recipientTitle: widget.chat.name,
          replyReference: replyReference ?? _replyReference,
          allowEphemeralMedia: capabilities.canSend,
          ephemeralUnavailableLabel: _ephemeralUnavailableLabel(capabilities),
        ),
      ),
    );
    if (!mounted) return null;
    return result;
  }

  EphemeralMediaCapabilities _ephemeralCapabilitiesFor(int itemCount) {
    final normalizedType = widget.chat.type.trim().toLowerCase();
    final conversationKind = widget.chat.isSavedMessages
        ? EphemeralConversationKind.savedMessages
        : switch (normalizedType) {
            'personal' || 'private' => EphemeralConversationKind.direct,
            'secret' => EphemeralConversationKind.secret,
            'bot' => EphemeralConversationKind.bot,
            'group' => EphemeralConversationKind.group,
            'channel' => EphemeralConversationKind.channel,
            'comments' ||
            'public_comments' => EphemeralConversationKind.publicComments,
            _ => EphemeralConversationKind.unknown,
          };
    return EphemeralMediaCapabilities.evaluate(
      EphemeralEligibilityContext(
        conversationKind: conversationKind,
        participantCount: widget.chat.participantIds.toSet().length,
        canSendMedia: _canSendMessages,
        // Secret sends remain fail-closed until a real E2EE session reports
        // authorization through the chat capability contract.
        secretSessionAuthorized: false,
        botEphemeralMediaEnabled: false,
        backendSupportsAtomicAlbums: false,
      ),
      itemCount: itemCount,
    );
  }

  String _ephemeralUnavailableLabel(EphemeralMediaCapabilities capabilities) {
    return switch (capabilities.denialReason) {
      EphemeralDenialReason.albumNotSupported =>
        _isRu
            ? 'Исчезающие альбомы недоступны без атомарного удаления на сервере'
            : 'Ephemeral albums require atomic server deletion',
      EphemeralDenialReason.notOneToOne =>
        _isRu
            ? 'Исчезающее медиа доступно только в личном чате один на один'
            : 'Ephemeral media is available only in one-to-one chats',
      EphemeralDenialReason.mediaPermissionDenied =>
        _isRu
            ? 'Нет разрешения на отправку медиа'
            : 'Media sending is not permitted',
      _ =>
        _isRu
            ? 'Исчезающее медиа недоступно в этом чате'
            : 'Ephemeral media is unavailable in this chat',
    };
  }

  /// Выбрать произвольный файл (PDF, документ, архив и т.п.) и отправить.
  Future<void> _pickAndSendFile() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: true,
        withData: false,
      );
    } catch (e) {
      debugPrint('❌ FilePicker.pickFiles: $e');
      if (mounted) {
        _showSnackBar(
          _isRu ? 'Не удалось открыть файлы' : 'Failed to open files',
          isError: true,
        );
      }
      return;
    }
    // Юзер мог уйти со страницы пока был открыт системный picker.
    if (!mounted) return;
    if (result == null || result.files.isEmpty) return;

    await _confirmAndSendPickedMedia(
      _pickedMediaFromPlatformFiles(result.files),
    );
  }

  Future<List<_PickedChatMedia>> _pickedMediaFromXFiles(
    List<XFile> files,
  ) async {
    final result = <_PickedChatMedia>[];
    for (final picked in files) {
      final path = picked.path;
      if (path.isEmpty) continue;
      final file = File(path);
      final ext = _extFromPath(path).toLowerCase();
      final isVideo = _isVideoExt(ext);
      final isImage = _isImageExt(ext);
      if (!isVideo && !isImage) continue;
      int? sizeBytes;
      try {
        final size = await file.length();
        if (size > 0) sizeBytes = size;
      } catch (_) {}
      result.add(
        _PickedChatMedia(
          file: file,
          type: isVideo ? 'video' : 'image',
          mimeType: _mimeFromExt(ext),
          displayName: picked.name.isEmpty ? null : picked.name,
          sizeBytes: sizeBytes,
          isVideo: isVideo,
        ),
      );
    }
    return result;
  }

  List<_PickedChatMedia> _pickedMediaFromPlatformFiles(
    List<PlatformFile> files,
  ) {
    final result = <_PickedChatMedia>[];
    for (final picked in files) {
      final path = picked.path;
      if (path == null || path.isEmpty) continue;
      final ext = (picked.extension ?? _extFromPath(path)).toLowerCase();
      final isVideo = _isVideoExt(ext);
      final isImage = _isImageExt(ext);
      result.add(
        _PickedChatMedia(
          file: File(path),
          type: isVideo ? 'video' : (isImage ? 'image' : 'file'),
          mimeType: _mimeFromExt(ext),
          displayName: picked.name,
          sizeBytes: picked.size,
          isVideo: isVideo,
        ),
      );
    }
    return result;
  }

  Future<void> _confirmAndSendPickedMedia(List<_PickedChatMedia> items) async {
    if (!mounted || items.isEmpty) return;
    final accepted = <_PickedChatMedia>[];
    final rejected = <_PickedChatMedia>[];
    for (final item in items) {
      final canCompress = item.type == 'image' || item.type == 'video';
      if (!canCompress &&
          UploadLimits.exceedsMediaLimit(
            item.sizeBytes,
            maxBytes: _currentUploadMaxBytes,
          )) {
        rejected.add(item);
      } else {
        accepted.add(item);
      }
    }
    if (rejected.isNotEmpty) {
      _showSnackBar(_tooLargeUploadSummary(rejected), isError: true);
    }
    if (accepted.isEmpty) return;
    items = accepted;
    final media = items
        .where((item) => item.type == 'image' || item.type == 'video')
        .toList(growable: false);
    final files = items
        .where((item) => item.type != 'image' && item.type != 'video')
        .toList(growable: false);

    if (media.isNotEmpty) {
      final selection = await _confirmMediaBeforeSend(media);
      if (!mounted || selection == null) return;
      _sendUnifiedMediaDraft(media, selection);
    }

    if (files.isEmpty) return;
    if (files.length > 1) {
      final quality = await _confirmMultipleMediaBeforeSend(files);
      if (!mounted || quality == null) return;
    }
    for (final item in files) {
      _sendPickedMedia(item, useReplyOverrideExactly: media.isNotEmpty);
    }
  }

  void _sendUnifiedMediaDraft(
    List<_PickedChatMedia> items,
    _MediaDraftSendSelection selection,
  ) {
    try {
      validateUnifiedMediaDraftForSend(selection.draft);
    } on UnifiedMediaDraftValidationException catch (error) {
      _showSnackBar(error.message, isError: true);
      return;
    }
    final replyReference = selection.replyReference;
    if (mounted) {
      setState(() {
        _replyReference = null;
        _replyingMessage = null;
      });
    }
    for (var index = 0; index < items.length; index++) {
      _sendPickedMedia(
        items[index].withDraft(
          selection.draft,
          index: index,
          quality: selection.quality,
        ),
        replyReferenceOverride: index == 0 ? replyReference : null,
        useReplyOverrideExactly: true,
      );
    }
  }

  void _sendPickedMedia(
    _PickedChatMedia item, {
    MessageReference? replyReferenceOverride,
    bool useReplyOverrideExactly = false,
  }) {
    unawaited(
      _sendPickedMediaCompressed(
        item,
        replyReferenceOverride: replyReferenceOverride,
        useReplyOverrideExactly: useReplyOverrideExactly,
      ),
    );
  }

  Future<void> _sendPickedMediaCompressed(
    _PickedChatMedia item, {
    MessageReference? replyReferenceOverride,
    bool useReplyOverrideExactly = false,
  }) async {
    var file = item.file;
    var sizeBytes = item.sizeBytes;
    try {
      if (item.type == 'image') {
        file = await MediaCompressor.compressImage(
          item.file,
          quality: item.quality,
        );
      } else if (item.type == 'video') {
        file = await MediaCompressor.compressVideo(
          item.file,
          quality: item.quality,
        );
      }
      final size = await file.length();
      if (size > 0) sizeBytes = size;
    } catch (e) {
      debugPrint('⚠️ media compression skipped: $e');
    }
    if (!mounted) return;
    final dimensions = await _readLocalMediaDimensions(
      file,
      type: item.type,
      mimeType: item.mimeType,
    );
    if (!mounted) return;
    if (UploadLimits.exceedsMediaLimit(
      sizeBytes,
      maxBytes: _currentUploadMaxBytes,
    )) {
      _showSnackBar(
        _tooLargeUploadMessage(
          item.displayName ?? _fileNameFromPath(file.path),
          sizeBytes ?? 0,
        ),
        isError: true,
      );
      return;
    }
    _uploadAndSendFile(
      file,
      type: item.type,
      mimeType: item.mimeType,
      displayName: item.displayName,
      sizeBytes: sizeBytes,
      width: dimensions?.width,
      height: dimensions?.height,
      caption: item.caption,
      captionPlacement: item.captionPlacement,
      viewOnce: item.viewOnce,
      viewOnceTtlSeconds: item.viewOnceTtlSeconds,
      mediaSendPolicy: item.sendPolicy,
      compressBeforeUpload: false,
      replyReferenceOverride: replyReferenceOverride,
      useReplyOverrideExactly: useReplyOverrideExactly,
    );
  }

  Future<MediaUploadQuality?> _confirmMultipleMediaBeforeSend(
    List<_PickedChatMedia> items,
  ) async {
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.black,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _isRu
                          ? 'Отправить ${items.length} файлов?'
                          : 'Send ${items.length} files?',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 220,
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, index) =>
                      _multiMediaPreviewTile(items[index]),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.send_rounded),
                  label: Text(_isRu ? 'Отправить' : 'Send'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return null;
    return _chooseMediaUploadQuality();
  }

  Future<MediaUploadQuality?> _chooseMediaUploadQuality() async {
    var selectedQuality = MediaUploadQuality.balanced;
    return showModalBottomSheet<MediaUploadQuality>(
      context: context,
      backgroundColor: Colors.black,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _isRu ? 'Качество отправки' : 'Send quality',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _buildMediaQualitySelector(
                  context: ctx,
                  selected: selectedQuality,
                  onChanged: (quality) =>
                      setModalState(() => selectedQuality = quality),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(ctx, selectedQuality),
                    icon: const Icon(Icons.send_rounded),
                    label: Text(_isRu ? 'Отправить' : 'Send'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _multiMediaPreviewTile(_PickedChatMedia item) {
    final file = item.file;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (item.type == 'image')
            Image.file(file, fit: BoxFit.cover)
          else
            Container(
              color: const Color(0xFF1F2933),
              alignment: Alignment.center,
              child: Icon(
                item.isVideo
                    ? Icons.play_circle_fill_rounded
                    : Icons.insert_drive_file_rounded,
                color: Colors.white70,
                size: 38,
              ),
            ),
          if (item.isVideo)
            const Align(
              alignment: Alignment.center,
              child: Icon(
                Icons.play_circle_fill_rounded,
                color: Colors.white,
                size: 42,
              ),
            ),
        ],
      ),
    );
  }

  String _extFromPath(String path) {
    final clean = Uri.tryParse(path)?.path ?? path;
    if (!clean.contains('.')) return '';
    return clean.split('.').last;
  }

  String _mimeFromExt(String ext) {
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'bmp':
        return 'image/bmp';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'pdf':
        return 'application/pdf';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'ppt':
        return 'application/vnd.ms-powerpoint';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'txt':
        return 'text/plain';
      case 'csv':
        return 'text/csv';
      case 'zip':
        return 'application/zip';
      case 'rar':
        return 'application/vnd.rar';
      case '7z':
        return 'application/x-7z-compressed';
      case 'mp3':
        return 'audio/mpeg';
      case 'wav':
        return 'audio/wav';
      case 'm4a':
        return 'audio/mp4';
      case 'mp4':
      case 'm4v':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      case 'apk':
        return 'application/vnd.android.package-archive';
      case 'json':
        return 'application/json';
      default:
        return 'application/octet-stream';
    }
  }

  bool _isVideoExt(String ext) =>
      ext == 'mp4' || ext == 'm4v' || ext == 'mov' || ext == 'webm';

  bool _isImageExt(String ext) => const {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'bmp',
    'heic',
    'heif',
  }.contains(ext);

  Future<_PickedImageDimensions?> _readImageFileDimensions(File file) async {
    try {
      final bytes = await file.readAsBytes();
      final codec = await instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final width = image.width;
      final height = image.height;
      image.dispose();
      codec.dispose();
      if (width <= 0 || height <= 0) return null;
      return _PickedImageDimensions(width, height);
    } catch (e) {
      debugPrint('⚠️ image dimensions skipped: $e');
      return null;
    }
  }

  Future<_PickedImageDimensions?> _readVideoFileDimensions(File file) async {
    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.file(file);
      await controller.initialize();
      final size = controller.value.size;
      final width = size.width.round();
      final height = size.height.round();
      if (!size.width.isFinite ||
          !size.height.isFinite ||
          width <= 0 ||
          height <= 0) {
        return null;
      }
      return _PickedImageDimensions(width, height);
    } catch (e) {
      debugPrint('⚠️ video dimensions skipped: $e');
      return null;
    } finally {
      await controller?.dispose();
    }
  }

  Future<_PickedImageDimensions?> _readLocalMediaDimensions(
    File file, {
    required String type,
    required String mimeType,
  }) async {
    final normalizedType = type.toLowerCase();
    final normalizedMime = mimeType.toLowerCase();
    final ext = _extFromPath(file.path).toLowerCase();
    if (normalizedType == 'image' ||
        normalizedMime.startsWith('image/') ||
        _isImageExt(ext)) {
      return _readImageFileDimensions(file);
    }
    if (normalizedType == 'video' ||
        normalizedType == 'video_circle' ||
        normalizedMime.startsWith('video/') ||
        _isVideoExt(ext)) {
      return _readVideoFileDimensions(file);
    }
    return null;
  }

  /// Запись «видеокружка» прямо в composer, без перехода на отдельный экран.
  Future<void> _recordVideoCircle() async {
    if (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) {
      await _startInlineVideoCircle();
      return;
    }
    await _recordVideoCircleFallback();
  }

  // Retained as the fallback gesture adapter for hosts that still wire the
  // legacy inline recorder instead of UnifiedRecorderCoordinator.
  // ignore: unused_element
  void _beginVideoCircleHold(LongPressStartDetails details) {
    _videoCircleGestureOrigin = details.globalPosition;
    _videoCircleCancelByGesture = false;
    if (mounted) {
      setState(() {
        _isVideoCircleLocked = false;
        _videoCircleSendDragDx = 0;
      });
    } else {
      _isVideoCircleLocked = false;
      _videoCircleSendDragDx = 0;
    }
    unawaited(_recordVideoCircle());
  }

  // ignore: unused_element
  void _updateVideoCircleHold(LongPressMoveUpdateDetails details) {
    final origin = _videoCircleGestureOrigin;
    if (origin == null || _videoCircleCancelByGesture) return;
    final delta = details.globalPosition - origin;
    if (!_isVideoCircleLocked && delta.dx <= -54) {
      _videoCircleCancelByGesture = true;
      HapticFeedback.lightImpact();
      unawaited(_cancelInlineVideoCircle());
      return;
    }
    if (!_isVideoCircleLocked && delta.dy <= -92) {
      HapticFeedback.mediumImpact();
      if (mounted) {
        setState(() => _isVideoCircleLocked = true);
      } else {
        _isVideoCircleLocked = true;
      }
    }
  }

  // ignore: unused_element
  void _endVideoCircleHold() {
    _videoCircleGestureOrigin = null;
    if (_videoCircleCancelByGesture || _isVideoCircleLocked) return;
    unawaited(_finishInlineVideoCircle(send: true));
  }

  // ignore: unused_element
  void _cancelVideoCircleHold() {
    _videoCircleGestureOrigin = null;
    if (_videoCircleCancelByGesture || _isVideoCircleLocked) return;
    unawaited(_cancelInlineVideoCircle());
  }

  Future<void> _startInlineVideoCircle() async {
    if (_isVideoCircleStarting || _isVideoCircleRecording) return;
    if (_isRecording || _recorder != null) {
      await _cancelRecording();
    }
    if (!mounted) return;

    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    setState(() {
      _isVideoCircleStarting = true;
      _isVideoCircleRecording = false;
      _videoCircleStopAfterStart = false;
      _videoCircleDiscardAfterStart = false;
      _isVideoCircleLocked = false;
      _videoCircleSendDragDx = 0;
      _videoCircleSeconds = 0;
      _videoCircleStartedAt = null;
    });
    HapticFeedback.mediumImpact();

    cam.CameraController? controller;
    try {
      final permissions = await <Permission>[
        Permission.camera,
        Permission.microphone,
      ].request();
      final hasPermissions = permissions.values.every((s) => s.isGranted);
      if (!hasPermissions) {
        throw Exception(
          _isRu
              ? 'Нет доступа к камере или микрофону'
              : 'Camera or microphone permission denied',
        );
      }

      final cameras = await cam.availableCameras();
      if (cameras.isEmpty) {
        throw Exception(_isRu ? 'Камера не найдена' : 'Camera not found');
      }
      final camera = cameras.firstWhere(
        (c) => c.lensDirection == cam.CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      controller = cam.CameraController(
        camera,
        cam.ResolutionPreset.medium,
        enableAudio: true,
        fps: 30,
        videoBitrate: 1400000,
        audioBitrate: 64000,
        imageFormatGroup: cam.ImageFormatGroup.jpeg,
      );
      controller.addListener(() {
        if (!mounted) return;
        if (controller?.value.hasError == true) {
          debugPrint(
            'video circle camera error: '
            '${controller?.value.errorDescription}',
          );
        }
      });

      _videoCircleCameraController = controller;
      if (mounted) setState(() {});
      await controller.initialize();
      try {
        await controller.setFlashMode(cam.FlashMode.off);
      } catch (_) {}
      await controller.startVideoRecording();
      if (!mounted) {
        await controller.stopVideoRecording();
        await controller.dispose();
        return;
      }

      _videoCircleStartedAt = DateTime.now();
      _videoCircleTimer?.cancel();
      _videoCircleTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final startedAt = _videoCircleStartedAt;
        final seconds = startedAt == null
            ? _videoCircleSeconds
            : DateTime.now().difference(startedAt).inSeconds.clamp(0, 30);
        setState(() => _videoCircleSeconds = seconds);
        if (seconds >= 30) {
          unawaited(_finishInlineVideoCircle(send: true));
        }
      });

      setState(() {
        _isVideoCircleStarting = false;
        _isVideoCircleRecording = true;
        _videoCircleSeconds = 0;
      });

      if (_videoCircleDiscardAfterStart) {
        _videoCircleDiscardAfterStart = false;
        unawaited(_finishInlineVideoCircle(send: false));
        return;
      }
      if (_videoCircleStopAfterStart) {
        _videoCircleStopAfterStart = false;
        unawaited(_finishInlineVideoCircle(send: true));
      }
    } catch (e) {
      debugPrint('❌ _startInlineVideoCircle: $e');
      _videoCircleTimer?.cancel();
      _videoCircleTimer = null;
      if (_videoCircleCameraController == controller) {
        _videoCircleCameraController = null;
      }
      await controller?.dispose();
      if (!mounted) return;
      setState(() {
        _isVideoCircleStarting = false;
        _isVideoCircleRecording = false;
        _videoCircleStopAfterStart = false;
        _videoCircleDiscardAfterStart = false;
        _isVideoCircleLocked = false;
        _videoCircleSendDragDx = 0;
        _videoCircleSeconds = 0;
        _videoCircleStartedAt = null;
      });
      _showSnackBar(
        _isRu
            ? 'Не удалось начать запись видеокружка'
            : 'Failed to start video message recording',
        isError: true,
      );
    }
  }

  Future<void> _finishInlineVideoCircle({required bool send}) async {
    if (_isVideoCircleStarting && !_isVideoCircleRecording) {
      if (send) {
        _videoCircleStopAfterStart = true;
      } else {
        _videoCircleDiscardAfterStart = true;
      }
      return;
    }

    final controller = _videoCircleCameraController;
    if (controller == null) {
      _resetInlineVideoCircleState();
      return;
    }

    _videoCircleTimer?.cancel();
    _videoCircleTimer = null;

    final startedAt = _videoCircleStartedAt;
    if (send && startedAt != null) {
      final elapsed = DateTime.now().difference(startedAt);
      if (elapsed < const Duration(milliseconds: 850)) {
        await Future.delayed(const Duration(milliseconds: 850) - elapsed);
      }
    }

    dynamic recordedFile;
    try {
      if (controller.value.isRecordingVideo) {
        recordedFile = await controller.stopVideoRecording();
      }
    } catch (e) {
      debugPrint('❌ stop inline video circle failed: $e');
    }

    if (_videoCircleCameraController == controller) {
      _videoCircleCameraController = null;
    }
    await controller.dispose();
    if (!mounted) return;

    final recordedSeconds = startedAt == null
        ? _videoCircleSeconds
        : DateTime.now().difference(startedAt).inSeconds.clamp(1, 30);
    _resetInlineVideoCircleState();

    final path = recordedFile?.path?.toString();
    if (!send || path == null || path.isEmpty) {
      if (path != null && path.isNotEmpty) {
        unawaited(File(path).delete().catchError((_) => File(path)));
      }
      return;
    }

    final file = File(path);
    if (!await file.exists()) return;

    final ext = _extFromPath(path).toLowerCase();
    final mimeType = _mimeFromExt(ext).startsWith('video/')
        ? _mimeFromExt(ext)
        : 'video/mp4';
    HapticFeedback.selectionClick();
    _uploadAndSendFile(
      file,
      type: 'video_circle',
      mimeType: mimeType,
      duration: recordedSeconds,
      includeAudio: true,
    );
  }

  void _resetInlineVideoCircleState() {
    if (!mounted) return;
    setState(() {
      _isVideoCircleStarting = false;
      _isVideoCircleRecording = false;
      _videoCircleStopAfterStart = false;
      _videoCircleDiscardAfterStart = false;
      _isVideoCircleLocked = false;
      _videoCircleSendDragDx = 0;
      _videoCircleSeconds = 0;
      _videoCircleStartedAt = null;
    });
  }

  Future<void> _cancelInlineVideoCircle() async {
    HapticFeedback.lightImpact();
    await _finishInlineVideoCircle(send: false);
  }

  Future<void> _recordVideoCircleFallback() async {
    try {
      final recording = await Navigator.of(context).push<VideoCircleRecording>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => const VideoCircleRecordScreen(),
        ),
      );
      if (!mounted) return;
      if (recording == null) return;
      _uploadAndSendFile(
        File(recording.path),
        type: 'video_circle',
        mimeType: 'video/mp4',
        duration: recording.durationSeconds,
        includeAudio: !recording.muted,
      );
    } catch (e) {
      debugPrint('❌ _recordVideoCircle: $e');
      if (mounted) {
        _showSnackBar(
          _isRu
              ? 'Не удалось записать видеокружок'
              : 'Failed to record video note',
          isError: true,
        );
      }
    }
  }

  void _showAttachMenu(bool isRu) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1C1C24) : Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _sheetHandle(),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    isRu ? 'Прикрепить' : 'Attach',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
              ),
              GridView.count(
                crossAxisCount: 4,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 14,
                crossAxisSpacing: 10,
                children: [
                  _attachTile(
                    label: isRu ? 'Галерея' : 'Gallery',
                    icon: Icons.photo_library_rounded,
                    gradient: const [Color(0xFF42A5F5), Color(0xFF1E88E5)],
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickAndSendImage(ImageSource.gallery);
                    },
                    isDark: isDark,
                  ),
                  _attachTile(
                    label: isRu ? 'Камера' : 'Camera',
                    icon: Icons.photo_camera_rounded,
                    gradient: const [Color(0xFFFF7043), Color(0xFFE53935)],
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickAndSendImage(ImageSource.camera);
                    },
                    isDark: isDark,
                  ),
                  _attachTile(
                    label: isRu ? 'Видео' : 'Video',
                    icon: Icons.video_library_rounded,
                    gradient: const [Color(0xFFAB47BC), Color(0xFF7B1FA2)],
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickAndSendVideo();
                    },
                    isDark: isDark,
                  ),
                  _attachTile(
                    label: isRu ? 'Файл' : 'File',
                    icon: Icons.insert_drive_file_rounded,
                    gradient: const [Color(0xFF26A69A), Color(0xFF00796B)],
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickAndSendFile();
                    },
                    isDark: isDark,
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }

  Widget _attachTile({
    required String label,
    required IconData icon,
    required List<Color> gradient,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: gradient,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: gradient.last.withValues(alpha: 0.35),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Icon(icon, color: Colors.white, size: 28),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 📤 UPLOAD & SEND FILE  ✅ ИСПРАВЛЕНО
  // ═══════════════════════════════════════════════════════════
  Future<void> _uploadAndSendFile(
    File file, {
    required String type,
    required String mimeType,
    String? displayName,
    int? sizeBytes,
    int? width,
    int? height,
    int? duration,
    String caption = '',
    MediaCaptionPlacement captionPlacement = MediaCaptionPlacement.below,
    bool viewOnce = false,
    int? viewOnceTtlSeconds,
    MediaSendPolicy? mediaSendPolicy,
    bool includeAudio = true,
    bool compressBeforeUpload = true,
    List<double> waveformSamples = const <double>[],
    String? clientMessageId,
    bool optimisticAlreadyInserted = false,
    Message? replyOverride,
    MessageReference? replyReferenceOverride,
    bool ownsTemporaryLocalFile = false,
    bool useReplyOverrideExactly = false,
    FutureOr<void> Function(Message message)? onServerCommitted,
  }) async {
    if (!_ensureSecretChatSendingReady()) return;
    final uploadMaxBytes = _currentUploadMaxBytes;
    if (!compressBeforeUpload) {
      final knownSize = sizeBytes ?? await _safeFileSize(file);
      if (UploadLimits.exceedsMediaLimit(knownSize, maxBytes: uploadMaxBytes)) {
        _showSnackBar(
          _tooLargeUploadMessage(
            displayName ?? _fileNameFromPath(file.path),
            knownSize ?? 0,
          ),
          isError: true,
        );
        if (clientMessageId != null && optimisticAlreadyInserted && mounted) {
          _removeTempUpload(clientMessageId);
        }
        if (ownsTemporaryLocalFile) {
          await _deleteTemporaryUploadFile(file);
        }
        return;
      }
    }
    final inferredDimensions = width == null || height == null
        ? await _readLocalMediaDimensions(file, type: type, mimeType: mimeType)
        : null;
    if (!mounted) {
      if (ownsTemporaryLocalFile) await _deleteTemporaryUploadFile(file);
      return;
    }
    final attachmentWidth = width ?? inferredDimensions?.width;
    final attachmentHeight = height ?? inferredDimensions?.height;
    final tempId =
        clientMessageId ??
        'temp_${DateTime.now().microsecondsSinceEpoch}_${file.path.hashCode.abs()}';
    final cancelToken = CancelToken();
    _uploadCancelTokens[tempId] = cancelToken;
    final me = _authService.currentUser;
    final resolvedSendPolicy =
        mediaSendPolicy ??
        (viewOnce
            ? viewOnceTtlSeconds == null
                  ? const MediaSendPolicy.viewOnce()
                  : MediaSendPolicy.timed(viewOnceTtlSeconds)
            : const MediaSendPolicy.normal());
    final protectedSend = resolvedSendPolicy.kind != MediaSendPolicyKind.normal;
    final reply = useReplyOverrideExactly
        ? replyOverride
        : replyOverride ?? _replyingMessage;
    var replyReference =
        replyReferenceOverride ??
        (useReplyOverrideExactly
            ? (reply == null
                  ? null
                  : messageReferenceFor(
                      reply,
                      sourceChatTitle: widget.chat.name,
                    ))
            : replyOverride == null
            ? _replyReference
            : messageReferenceFor(
                replyOverride,
                sourceChatTitle: widget.chat.name,
              ));
    if (protectedSend && replyReference != null) {
      try {
        replyReference = decodeMediaDraftReplyReference(
          encodeProtectedMediaDraftReplyReference(
            replyReference,
            targetChatId: widget.chat.id,
          ),
        );
      } on UnifiedMediaDraftValidationException catch (error) {
        _showSnackBar(error.message, isError: true);
        if (clientMessageId != null && optimisticAlreadyInserted && mounted) {
          _removeTempUpload(clientMessageId);
        }
        return;
      }
    }
    final replyMetadata = replyReference == null
        ? null
        : ReplyMetadata.replyingTo(source: replyReference);
    final isCrossChatReference =
        replyReference != null &&
        (replyReference.isCrossChat ||
            replyReference.sourceChatId != widget.chat.id);
    if (isCrossChatReference) {
      _uploadCancelTokens.remove(tempId);
      if (clientMessageId != null && optimisticAlreadyInserted && mounted) {
        _removeTempUpload(clientMessageId);
      }
      if (ownsTemporaryLocalFile) {
        await _deleteTemporaryUploadFile(file);
      }
      _showSnackBar(
        _isRu
            ? 'Медиа пока нельзя прикрепить к ответу в другой чат'
            : 'Media cannot be attached to a cross-chat reply yet',
        isError: true,
      );
      return;
    }
    final ttlSeconds = resolvedSendPolicy.kind == MediaSendPolicyKind.timed
        ? (resolvedSendPolicy.seconds ?? 10).clamp(1, 3600).toInt()
        : null;
    final isVideoCircleUpload =
        type.toLowerCase() == 'video_circle' ||
        type.toLowerCase() == 'video_round' ||
        type.toLowerCase() == 'round_video';
    final cleanCaption = caption.trim();
    var shouldDeleteOwnedLocalFile = false;
    final captionDocument = cleanCaption.isEmpty
        ? null
        : CaptionDocument(plainText: cleanCaption);

    final tempMsg = Message(
      id: tempId,
      clientMessageId: tempId,
      chatId: widget.chat.id,
      // Protected bubbles never retain a clear caption in the ordinary
      // Message/cache model. The upload request owns the transient caption
      // until the encrypted ephemeral pipeline accepts it.
      text: protectedSend ? '' : cleanCaption,
      attachments: [
        MessageAttachment(
          url: '',
          type: type,
          name: displayName,
          size: sizeBytes,
          width: attachmentWidth,
          height: attachmentHeight,
          duration: duration,
          localPath: file.path,
          viewOnce: protectedSend,
          viewOnceTtlSeconds: ttlSeconds,
          videoCircle: isVideoCircleUpload,
          waveformSamples: waveformSamples,
        ),
      ],
      senderId: _currentUserId,
      senderName: me?.displayName ?? me?.username ?? '',
      timestamp: DateTime.now(),
      isMe: true,
      status: MessageStatus.sending,
      ttlSeconds: ttlSeconds,
      mediaCaption: protectedSend ? null : captionDocument,
      captionPlacement: captionPlacement,
      replyMetadata: replyMetadata,
      replyToId: isCrossChatReference
          ? null
          : replyReference?.sourceMessageId ?? reply?.id,
      replyTo: reply != null
          ? MessageReply(
              messageId: reply.id,
              senderName: reply.senderName,
              text: reply.text,
              attachmentType: _replyAttachmentTypeForMessage(reply),
            )
          : null,
    );

    _mediaRetryActions[tempId] = () => _uploadAndSendFile(
      file,
      type: type,
      mimeType: mimeType,
      displayName: displayName,
      sizeBytes: sizeBytes,
      width: attachmentWidth,
      height: attachmentHeight,
      duration: duration,
      caption: caption,
      captionPlacement: captionPlacement,
      viewOnce: viewOnce,
      viewOnceTtlSeconds: viewOnceTtlSeconds,
      mediaSendPolicy: resolvedSendPolicy,
      includeAudio: includeAudio,
      compressBeforeUpload: compressBeforeUpload,
      waveformSamples: waveformSamples,
      clientMessageId: tempId,
      optimisticAlreadyInserted: true,
      replyOverride: reply,
      replyReferenceOverride: replyReference,
      ownsTemporaryLocalFile: ownsTemporaryLocalFile,
      useReplyOverrideExactly: true,
      onServerCommitted: onServerCommitted,
    );

    if (mounted && !optimisticAlreadyInserted) {
      setState(() {
        _messages = _applyGrouping([..._messages, tempMsg]);
        _messageIds.add(tempId);
        _uploadProgress[tempId] = 0;
        _replyingMessage = null;
      });
      _scrollToBottom();
    } else if (mounted) {
      setState(() => _uploadProgress[tempId] = 0);
    }

    try {
      // ── Шаг 1: загружаем файл ──────────────────────────────
      debugPrint('media upload started: type=$type');
      final fileUrl = await FileService().uploadFile(
        file,
        type: type,
        mimeType: mimeType,
        includeAudio: includeAudio,
        compress: compressBeforeUpload,
        maxBytes: uploadMaxBytes,
        cancelToken: cancelToken,
        onProgress: (progress) {
          if (!mounted) return;
          _sendTransitionCoordinator.markUploading(tempId, progress);
          setState(() {
            _uploadProgress[tempId] = progress.clamp(0.0, 1.0);
          });
        },
      );
      debugPrint('media upload completed: type=$type');

      if (cancelToken.isCancelled) {
        shouldDeleteOwnedLocalFile = true;
        _removeTempUpload(tempId);
        return;
      }

      if (fileUrl == null) {
        debugPrint('❌ fileUrl == null — загрузка не удалась');
        if (mounted) {
          setState(() => _uploadProgress.remove(tempId));
          _markError(tempId);
        }
        return;
      }

      // Обновляем URL в temp-сообщении чтобы превью показалось
      if (mounted) {
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == tempId);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              attachments: [
                MessageAttachment(
                  url: fileUrl,
                  type: type,
                  name: displayName,
                  size: sizeBytes,
                  width: attachmentWidth,
                  height: attachmentHeight,
                  duration: duration,
                  localPath: file.path,
                  viewOnce: protectedSend,
                  viewOnceTtlSeconds: ttlSeconds,
                  videoCircle: isVideoCircleUpload,
                  waveformSamples: waveformSamples,
                ),
              ],
            );
          }
        });
      }

      // ── Шаг 2: получаем токен ──────────────────────────────
      final token = await SecureStorageService.getAccessToken();
      if (token == null) {
        debugPrint('❌ token == null');
        if (mounted) _markError(tempId);
        return;
      }

      // ── Шаг 3: отправляем сообщение ───────────────────────
      final attachmentBody = <String, dynamic>{'url': fileUrl, 'type': type};
      if (cleanCaption.isNotEmpty) {
        attachmentBody['caption'] = cleanCaption;
        attachmentBody['media_caption'] = captionDocument!.toJson();
      }
      attachmentBody['caption_placement'] = captionPlacement.wireValue;
      if (isVideoCircleUpload) {
        attachmentBody['is_video_circle'] = true;
        attachmentBody['video_circle'] = true;
        attachmentBody['shape'] = 'circle';
      }
      if (displayName != null && displayName.isNotEmpty) {
        attachmentBody['name'] = displayName;
      }
      if (sizeBytes != null) attachmentBody['size'] = sizeBytes;
      if (attachmentWidth != null) attachmentBody['width'] = attachmentWidth;
      if (attachmentHeight != null) attachmentBody['height'] = attachmentHeight;
      if (duration != null) attachmentBody['duration'] = duration;
      if (waveformSamples.isNotEmpty) {
        attachmentBody['waveform_samples'] = waveformSamples;
      }
      if (protectedSend) {
        attachmentBody['view_once'] = true;
        attachmentBody['ephemeral_policy'] = resolvedSendPolicy.toJson();
        if (ttlSeconds != null) {
          attachmentBody['ttl_seconds'] = ttlSeconds;
          attachmentBody['view_once_ttl_seconds'] = ttlSeconds;
          attachmentBody['delete_after_seconds'] = ttlSeconds;
        }
      }
      final messageBody = <String, dynamic>{
        'chat_id': widget.chat.id,
        'client_temp_id': tempId,
        'client_message_id': tempId,
        'attachments': [attachmentBody],
        'content': <String, dynamic>{
          'attachments': <Map<String, dynamic>>[attachmentBody],
        },
        'revision': 7,
        if (protectedSend) 'ephemeral_policy': resolvedSendPolicy.toJson(),
      };
      if (cleanCaption.isNotEmpty) {
        messageBody['text'] = cleanCaption;
        messageBody['caption'] = cleanCaption;
        messageBody['media_caption'] = captionDocument!.toJson();
      } else {
        messageBody['text'] = '';
      }
      messageBody['caption_placement'] = captionPlacement.wireValue;
      if (protectedSend) {
        messageBody['view_once'] = true;
        if (ttlSeconds != null) {
          messageBody['ttl_seconds'] = ttlSeconds;
          messageBody['delete_after_seconds'] = ttlSeconds;
        }
      }
      if (replyReference != null) {
        messageBody['reply_metadata'] = replyMetadata!.toJson();
        messageBody['source_reference'] = replyReference.toJson();
        messageBody['reply_reference'] = replyReference.toJson();
        if (isCrossChatReference) {
          messageBody['source_chat_id'] = replyReference.sourceChatId;
          messageBody['source_message_id'] = replyReference.sourceMessageId;
          messageBody['source_revision'] = replyReference.sourceRevision;
          if (replyReference.sourceThreadId != null) {
            messageBody['source_thread_id'] = replyReference.sourceThreadId;
          }
        } else {
          messageBody['reply_to'] = replyReference.sourceMessageId;
          messageBody['reply_to_message_id'] = replyReference.sourceMessageId;
        }
        if (!isCrossChatReference &&
            replyMetadata.threadRootMessageId != null) {
          messageBody['thread_root_message_id'] =
              replyMetadata.threadRootMessageId;
        }
        if (replyReference.quote != null) {
          messageBody['quote'] = replyReference.quote!.toJson();
        }
      } else if (reply != null) {
        messageBody['reply_to'] = reply.id;
        messageBody['reply_to_message_id'] = reply.id;
      }

      final response = await _postMediaMessageWithRetry(
        '/messages/',
        options: Options(contentType: Headers.jsonContentType),
        data: messageBody,
        cancelToken: cancelToken,
      );

      debugPrint('media message response: status=${response.statusCode}');

      if (!mounted) {
        shouldDeleteOwnedLocalFile = true;
        return;
      }

      if (response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300) {
        dynamic rawData = response.data;
        if (rawData is Map<String, dynamic> && rawData['message'] is Map) {
          rawData = rawData['message'];
        }

        if (rawData is Map<String, dynamic>) {
          final sent = Message.fromJson(rawData, currentUserId: _currentUserId);
          final sentAttachments = sent.attachments
              .map((att) {
                final normalized = att.copyWith(
                  type: isVideoCircleUpload && !att.videoCircle
                      ? 'video_circle'
                      : null,
                  viewOnce: att.viewOnce || protectedSend,
                  viewOnceTtlSeconds: att.viewOnceTtlSeconds ?? ttlSeconds,
                  videoCircle: att.videoCircle || isVideoCircleUpload,
                  waveformSamples: att.waveformSamples.isNotEmpty
                      ? att.waveformSamples
                      : waveformSamples,
                );
                return ownsTemporaryLocalFile
                    ? normalized
                    : normalized.copyWith(localPath: file.path);
              })
              .toList(growable: false);
          final fixed = _preserveReplyPreview(
            _fixIsMe(sent).copyWith(
              status: MessageStatus.sent,
              clientMessageId: tempId,
              text: protectedSend
                  ? ''
                  : sent.text.trim().isEmpty && cleanCaption.isNotEmpty
                  ? cleanCaption
                  : null,
              mediaCaption: protectedSend
                  ? null
                  : sent.mediaCaption ?? captionDocument,
              captionPlacement: protectedSend || sent.mediaCaption == null
                  ? captionPlacement
                  : sent.captionPlacement,
              replyMetadata: sent.replyMetadata ?? replyMetadata,
              attachments: sentAttachments,
              ttlSeconds: sent.ttlSeconds ?? ttlSeconds,
            ),
            tempMsg,
          );

          var reconciled = fixed;
          setState(() {
            final localIndex = _messages.indexWhere(
              (message) =>
                  message.id == tempId || message.stableClientId == tempId,
            );
            final serverIndex = _messages.indexWhere(
              (message) => message.id == fixed.id,
            );
            if (localIndex != -1) {
              reconciled = _preserveOutgoingDeliveryState(
                reconciled,
                _messages[localIndex],
              );
            }
            if (serverIndex != -1 && serverIndex != localIndex) {
              reconciled = _preserveOutgoingDeliveryState(
                reconciled,
                _messages[serverIndex],
              );
            }

            if (localIndex != -1) {
              _messageIds.remove(_messages[localIndex].id);
              _messages[localIndex] = reconciled;
              if (serverIndex != -1 && serverIndex != localIndex) {
                _messages.removeAt(serverIndex);
              }
            } else if (serverIndex != -1) {
              _messages[serverIndex] = reconciled;
            } else {
              _messages.add(reconciled);
              _messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
            }

            _messageIds.remove(tempId);
            _messageIds.add(reconciled.id);
            _uploadProgress.remove(tempId);
            _uploadCancelTokens.remove(tempId);
            _messages = _applyGrouping(_messages);
          });

          _mediaRetryActions.remove(tempId);
          _mediaRetryInFlight.remove(tempId);

          await MessageCacheService.addMessage(
            widget.chat.id,
            reconciled,
            accountId: _cacheAccountId,
          );
          _sendTransitionCoordinator.markDelivered(tempId);
          _sendTransitionCoordinator.forget(tempId);
          shouldDeleteOwnedLocalFile = true;
          if (onServerCommitted != null) {
            try {
              await onServerCommitted(reconciled);
            } catch (error, stackTrace) {
              // The server commit is authoritative. A local cleanup failure
              // must retain recovery material, but must never turn an already
              // committed message into a retry that could send it twice.
              debugPrint(
                'post-commit media cleanup failed: $error\n$stackTrace',
              );
            }
          }
          return;
        }
      }

      // Once a successful response was decoded above, the server owns the
      // message and a late local Cancel must not hide it. For every other
      // response, cancellation still wins and removes the optimistic row.
      if (cancelToken.isCancelled) {
        shouldDeleteOwnedLocalFile = true;
        _removeTempUpload(tempId);
        return;
      }

      debugPrint('❌ Сервер вернул ошибку: ${response.statusCode}');
      if (mounted) {
        setState(() => _uploadProgress.remove(tempId));
        _markError(tempId);
        _showSnackBar(
          _extractMediaMessageSendError(response.data, response.statusCode),
          isError: true,
        );
      }
    } on UploadTooLargeException catch (e) {
      shouldDeleteOwnedLocalFile = true;
      debugPrint('media upload rejected: too_large');
      if (mounted) {
        _removeTempUpload(tempId);
        _showSnackBar(
          _tooLargeUploadMessage(e.fileName, e.sizeBytes),
          isError: true,
        );
      }
    } catch (error) {
      if (cancelToken.isCancelled) {
        shouldDeleteOwnedLocalFile = true;
        if (mounted) _removeTempUpload(tempId);
        return;
      }
      debugPrint('media upload failed: ${error.runtimeType}');
      if (mounted) {
        setState(() => _uploadProgress.remove(tempId));
        _markError(tempId);
      }
    } finally {
      if (identical(_uploadCancelTokens[tempId], cancelToken)) {
        _uploadCancelTokens.remove(tempId);
      }
      if (ownsTemporaryLocalFile && shouldDeleteOwnedLocalFile) {
        await _deleteTemporaryUploadFile(file);
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🎵 VOICE PLAYBACK
  // ═══════════════════════════════════════════════════════════
  /// Переключить play/pause для голосового сообщения.
  /// Если другое сообщение уже играет — корректно останавливает его
  /// и переходит на новое.
  Future<int?> _safeFileSize(File file) async {
    try {
      final size = await file.length();
      return size > 0 ? size : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _deleteTemporaryUploadFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // The OS may have already purged the temporary item.
    }
  }

  String _fileNameFromPath(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty || parts.last.trim().isEmpty ? 'file' : parts.last;
  }

  String _tooLargeUploadSummary(List<_PickedChatMedia> items) {
    if (items.length == 1) {
      final item = items.first;
      return _tooLargeUploadMessage(
        item.displayName ?? _fileNameFromPath(item.file.path),
        item.sizeBytes ?? 0,
      );
    }
    final max = UploadLimits.formatBytes(_currentUploadMaxBytes);
    return _isRu
        ? 'Не добавлено файлов: ${items.length}. Максимальный размер файла - $max.'
        : 'Skipped ${items.length} files. Maximum file size is $max.';
  }

  String _tooLargeUploadMessage(String fileName, int sizeBytes) {
    final name = fileName.trim().isEmpty
        ? (_isRu ? 'Файл' : 'File')
        : fileName.trim();
    final size = UploadLimits.formatBytes(sizeBytes);
    final max = UploadLimits.formatBytes(_currentUploadMaxBytes);
    return _isRu
        ? '$name слишком большой ($size). Максимум $max.'
        : '$name is too large ($size). Maximum is $max.';
  }

  int get _currentUploadMaxBytes {
    final value = EntitlementsService.instance.current.maxFileSizeBytes;
    return value > 0 ? value : UploadLimits.maxMediaBytes;
  }

  void _cancelUpload(String tempId) {
    _uploadCancelTokens.remove(tempId)?.cancel('cancelled_by_user');
    _removeTempUpload(tempId);
  }

  void _removeTempUpload(String tempId) {
    if (!mounted) return;
    final ownedDraftPaths = _messages
        .where((message) => message.id == tempId)
        .expand((message) => message.attachments)
        .map((attachment) => attachment.localPath?.trim())
        .whereType<String>()
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
    _sendTransitionCoordinator.cancel(tempId);
    _sendTransitionCoordinator.forget(tempId);
    _mediaRetryActions.remove(tempId);
    _mediaRetryInFlight.remove(tempId);
    setState(() {
      _uploadProgress.remove(tempId);
      _uploadCancelTokens.remove(tempId);
      _messageIds.remove(tempId);
      _messages.removeWhere((m) => m.id == tempId);
      _messages = _applyGrouping(_messages);
    });
    for (final path in ownedDraftPaths) {
      unawaited(_deleteOwnedAttachmentDraftPath(path));
    }
  }

  Future<void> _deleteOwnedAttachmentDraftPath(String path) async {
    try {
      final temporary = await getTemporaryDirectory();
      final ownedRoot = Directory(
        '${temporary.path}/nexus_attachment_drafts',
      ).absolute.path;
      final candidate = File.fromUri(
        Uri.file(path).normalizePath(),
      ).absolute.path;
      final prefix = '$ownedRoot${Platform.pathSeparator}';
      if (!candidate.startsWith(prefix)) return;
      await _deleteTemporaryUploadFile(File(candidate));
    } catch (_) {
      // Only Nexus-owned draft files are eligible for this cleanup path.
    }
  }

  Future<Response<dynamic>> _postMediaMessageWithRetry(
    String path, {
    required Options options,
    required Map<String, dynamic> data,
    required CancelToken cancelToken,
  }) async {
    const delays = [Duration(milliseconds: 450), Duration(milliseconds: 1400)];
    for (var attempt = 0; attempt <= delays.length; attempt++) {
      try {
        final response = await ApiClient.I.dio.post<dynamic>(
          path,
          options: options,
          data: data,
          cancelToken: cancelToken,
        );
        final retryable = _isRetryableMediaStatus(response.statusCode);
        if (!retryable || attempt >= delays.length) {
          return response;
        }
        await Future<void>.delayed(delays[attempt]);
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        final retryable =
            e.type == DioExceptionType.connectionError ||
            e.type == DioExceptionType.sendTimeout ||
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            (e.type == DioExceptionType.badResponse &&
                _isRetryableMediaStatus(status));
        if (!retryable || attempt >= delays.length) {
          rethrow;
        }
        await Future<void>.delayed(delays[attempt]);
      }
    }
    throw StateError('unreachable media message retry state');
  }

  bool _isRetryableMediaStatus(int? status) =>
      status == 408 || status == 429 || (status != null && status >= 500);

  String _extractMediaMessageSendError(dynamic body, int? status) {
    try {
      if (body is Map) {
        final detail = body['detail'];
        if (detail is String && detail.trim().isNotEmpty) return detail.trim();
        if (detail is List && detail.isNotEmpty) {
          final first = detail.first;
          if (first is Map && first['msg'] is String) {
            final msg = (first['msg'] as String).trim();
            if (msg.isNotEmpty) return msg;
          }
        }
        final message = body['message'];
        if (message is String && message.trim().isNotEmpty) {
          return message.trim();
        }
      } else if (body is String &&
          body.trim().isNotEmpty &&
          body.length < 300) {
        return body.trim();
      }
    } catch (_) {}
    return status == null
        ? (_isRu ? 'Не удалось отправить медиа' : 'Failed to send media')
        : (_isRu
              ? 'Сервер отклонил медиа-сообщение ($status)'
              : 'Server rejected media message ($status)');
  }

  MessageAttachment _voiceAttachmentFor(Message message) {
    return message.attachments.firstWhere(
      _isVoiceLikeAttachment,
      orElse: () => message.attachments.first,
    );
  }

  void _bindVoicePlayerStreams(Message message, AudioPlayer player) {
    _positionSub?.cancel();
    _durationSub?.cancel();
    _playerStateSub?.cancel();
    _positionSub = player
        .createPositionStream(
          minPeriod: const Duration(milliseconds: 33),
          maxPeriod: const Duration(milliseconds: 50),
        )
        .listen((p) {
          if (!mounted || _audioPlayer != player) return;
          if (_playingMessageId != message.id) return;
          if (_voiceCompleted) return;
          final nextPosition =
              _playDuration > Duration.zero && p > _playDuration
              ? _playDuration
              : p;
          setState(() => _playPosition = nextPosition);
        });
    _durationSub = player.durationStream.listen((d) {
      if (!mounted || _audioPlayer != player) return;
      if (d == null || d.inMilliseconds <= 0) return;
      if (_playingMessageId != message.id) return;
      setState(() => _playDuration = d);
    });
    _playerStateSub = player.playerStateStream.listen((s) {
      if (!mounted || _audioPlayer != player) return;
      if (_playingMessageId != message.id) return;
      if (s.processingState == ProcessingState.completed) {
        final resolvedDuration =
            player.duration ??
            (_playDuration > Duration.zero ? _playDuration : _playPosition);
        setState(() {
          _isAudioPlaying = false;
          _voiceCompleted = true;
          if (resolvedDuration > Duration.zero) {
            _playDuration = resolvedDuration;
            _playPosition = resolvedDuration;
          }
        });
        unawaited(_disposeAudioPlayer(stopBeforeDispose: false));
      } else if (_isAudioPlaying != s.playing) {
        setState(() {
          _isAudioPlaying = s.playing;
          if (s.playing) _voiceCompleted = false;
        });
      }
    });
  }

  Future<Duration?> _loadVoicePlayerSource(
    AudioPlayer player,
    MessageAttachment attachment,
  ) async {
    final localPath = attachment.localPath;
    if (localPath != null &&
        localPath.isNotEmpty &&
        File(localPath).existsSync()) {
      return player.setFilePath(localPath);
    }
    if (attachment.url.isNotEmpty) {
      return player.setUrl(attachment.url);
    }
    return null;
  }

  Future<AudioPlayer?> _prepareVoicePlayer(
    Message message,
    MessageAttachment attachment, {
    required bool playing,
  }) async {
    await _disposeAudioPlayer();
    final player = AudioPlayer();
    _audioPlayer = player;
    _bindVoicePlayerStreams(message, player);

    Duration? initialDur;
    try {
      initialDur = await _loadVoicePlayerSource(player, attachment);
    } on PlayerException catch (e) {
      debugPrint('voice source PlayerException: ${e.code} ${e.message}');
      await _failVoicePlayback('Не удалось открыть голосовое');
      return null;
    } catch (e) {
      debugPrint('voice source failed: $e');
      await _failVoicePlayback('Не удалось загрузить аудио');
      return null;
    }

    initialDur ??= player.duration;
    if (!mounted || _audioPlayer != player) return null;
    final fallback = Duration(seconds: attachment.duration ?? 0);
    try {
      await player.setSpeed(_voicePlaybackSpeed);
    } catch (e) {
      debugPrint('voice initial speed: $e');
    }
    if (!mounted || _audioPlayer != player) return null;
    setState(() {
      _playingMessageId = message.id;
      _playPosition = Duration.zero;
      _playDuration = (initialDur != null && initialDur.inMilliseconds > 0)
          ? initialDur
          : fallback;
      _isAudioPlaying = playing;
      _voiceCompleted = false;
    });
    return player;
  }

  Future<void> _toggleVoice(Message message) async {
    if (_usesSharedVoicePlayer) {
      await VoicePlaybackService.instance.toggle(
        message,
        chatId: widget.chat.id,
        chatTitle: widget.chat.name,
      );
      return;
    }
    if (_voiceBusy) return; // защита от спама тапов
    if (message.attachments.isEmpty) return;
    final attachment = _voiceAttachmentFor(message);

    // Pause: то же сообщение, играет.
    if (_playingMessageId == message.id && _isAudioPlaying) {
      try {
        await _audioPlayer?.pause();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _isAudioPlaying = false;
          _voiceCompleted = false;
        });
      }
      return;
    }

    // Resume: то же сообщение, на паузе → просто play().
    if (_playingMessageId == message.id &&
        !_isAudioPlaying &&
        _audioPlayer != null) {
      final player = _audioPlayer!;
      try {
        if (_voiceCompleted ||
            player.processingState == ProcessingState.completed) {
          await player.seek(Duration.zero);
          if (mounted) {
            setState(() {
              _voiceCompleted = false;
              _playPosition = Duration.zero;
            });
          }
        }
        await player.setSpeed(_voicePlaybackSpeed);
        unawaited(
          player.play().catchError((Object e, StackTrace st) {
            if (_audioPlayer != player) return;
            debugPrint('❌ resume voice failed: $e');
            unawaited(_failVoicePlayback('Не удалось воспроизвести'));
          }),
        );
      } catch (e) {
        debugPrint('❌ resume voice failed: $e');
        await _failVoicePlayback('Не удалось воспроизвести');
        return;
      }
      if (mounted && _audioPlayer == player) {
        setState(() {
          _isAudioPlaying = true;
          _voiceCompleted = false;
        });
      }
      return;
    }

    // Switch: новое сообщение → пересоздаём плеер.
    _voiceBusy = true;
    try {
      final player = await _prepareVoicePlayer(
        message,
        attachment,
        playing: true,
      );
      if (player == null) return;

      try {
        unawaited(
          player.play().catchError((Object e, StackTrace st) {
            if (_audioPlayer != player) return;
            debugPrint('❌ play voice failed: $e');
            unawaited(_failVoicePlayback('Не удалось воспроизвести'));
          }),
        );
      } catch (e) {
        debugPrint('❌ play voice failed: $e');
        await _failVoicePlayback('Не удалось воспроизвести');
      }
    } finally {
      _voiceBusy = false;
    }
  }

  /// Откат при ошибке воспроизведения: чистим состояние и показываем
  /// сообщение пользователю.
  Future<void> _failVoicePlayback(String message) async {
    await _disposeAudioPlayer();
    if (!mounted) return;
    setState(() {
      _isAudioPlaying = false;
      _voiceCompleted = false;
      _playPosition = Duration.zero;
      _playDuration = Duration.zero;
      _playingMessageId = null;
    });
    _showSnackBar(message);
  }

  /// Полностью останавливает и освобождает плеер + подписки.
  Future<void> _disposeAudioPlayer({bool stopBeforeDispose = true}) async {
    final player = _audioPlayer;
    _audioPlayer = null;
    _positionSub?.cancel();
    _durationSub?.cancel();
    _playerStateSub?.cancel();
    _positionSub = null;
    _durationSub = null;
    _playerStateSub = null;
    if (player == null) return;
    if (stopBeforeDispose) {
      try {
        await player.stop();
      } catch (_) {}
    }
    try {
      await player.dispose();
    } catch (_) {}
  }

  /// Перемотка голосового в произвольную позицию (0..1).
  /// Если плеер ещё не запущен, он подготавливается без автозапуска.
  Future<void> _seekVoiceTo(Message message, double fraction) async {
    if (_usesSharedVoicePlayer) {
      await VoicePlaybackService.instance.seek(
        message,
        fraction,
        chatId: widget.chat.id,
        chatTitle: widget.chat.name,
      );
      return;
    }
    if (message.attachments.isEmpty) return;
    final attachment = _voiceAttachmentFor(message);
    final needsPlayer = _playingMessageId != message.id || _audioPlayer == null;
    if (needsPlayer) {
      if (_voiceBusy) return;
      _voiceBusy = true;
      try {
        final player = await _prepareVoicePlayer(
          message,
          attachment,
          playing: false,
        );
        if (player == null || !mounted) return;
      } finally {
        _voiceBusy = false;
      }
    }

    // Длительность: сначала из плеера, потом из attachment.
    var dur = _playDuration;
    if (dur.inMilliseconds <= 0) {
      final liveDur = _audioPlayer?.duration;
      if (liveDur != null && liveDur.inMilliseconds > 0) dur = liveDur;
    }
    if (dur.inMilliseconds <= 0) {
      dur = Duration(seconds: attachment.duration ?? 0);
    }
    if (_audioPlayer == null || dur.inMilliseconds <= 0) return;

    final target = Duration(
      milliseconds: (fraction * dur.inMilliseconds).round(),
    );
    try {
      final player = _audioPlayer!;
      final reachedEnd = target >= dur && dur > Duration.zero;
      final safeTarget = reachedEnd && dur.inMilliseconds > 20
          ? dur - const Duration(milliseconds: 20)
          : target;
      await player.seek(safeTarget);
      if (reachedEnd) {
        try {
          await player.pause();
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _playPosition = target;
          _voiceCompleted = reachedEnd;
          if (_voiceCompleted) {
            _isAudioPlaying = false;
          } else if (needsPlayer) {
            _isAudioPlaying = false;
          }
        });
      }
      if (reachedEnd) {
        unawaited(_disposeAudioPlayer(stopBeforeDispose: false));
      }
    } catch (e) {
      debugPrint('❌ seek voice: $e');
    }
  }

  /// Формат `M:SS`, либо `H:MM:SS` для длинных голосовых.
  Future<void> _cycleVoicePlaybackSpeed() async {
    if (_usesSharedVoicePlayer) {
      await VoicePlaybackService.instance.cycleSpeed();
      return;
    }
    const speeds = [1.0, 1.5, 2.0];
    final index = speeds.indexWhere(
      (speed) => (speed - _voicePlaybackSpeed).abs() < 0.01,
    );
    final next = speeds[(index + 1) % speeds.length];
    if (mounted) setState(() => _voicePlaybackSpeed = next);
    try {
      await _audioPlayer?.setSpeed(next);
    } catch (e) {
      debugPrint('voice speed: $e');
    }
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      final mm = minutes.toString().padLeft(2, '0');
      return '$hours:$mm:$seconds';
    }
    return '$minutes:$seconds';
  }

  // ═══════════════════════════════════════════════════════════
  // 🔧 UI HELPERS
  // ═══════════════════════════════════════════════════════════
  void _scrollToBottom({bool animated = true}) {
    if (_scrollToBottomQueued) return;
    _scrollToBottomQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToBottomQueued = false;
      if (!mounted) return;
      if (!_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      if (animated) {
        _scrollController.animateTo(
          max,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(max);
      }
    });
  }

  void _showSnackBar(String msg, {bool isError = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 5),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(12),
      ),
    );
  }

  String _formatTime(DateTime time) {
    final t = time.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
  }

  String _dateSeparatorLabel(DateTime date, bool isRu) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final d = DateTime(date.year, date.month, date.day);
    if (d == today) return isRu ? 'Сегодня' : 'Today';
    if (d == yesterday) return isRu ? 'Вчера' : 'Yesterday';
    return '${date.day.toString().padLeft(2, '0')}.'
        '${date.month.toString().padLeft(2, '0')}.'
        '${date.year}';
  }

  bool _needsDateSeparator(int index) {
    if (index == 0) return true;
    final a = _messages[index - 1].timestamp;
    final b = _messages[index].timestamp;
    return a.day != b.day || a.month != b.month || a.year != b.year;
  }

  Widget _sheetHandle() => Center(
    child: Container(
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      width: 36,
      height: 4,
      decoration: BoxDecoration(
        color: Colors.grey.shade400,
        borderRadius: BorderRadius.circular(2),
      ),
    ),
  );

  bool _canStartCall() {
    return widget.chat.canStartCall(_currentUserId);
  }

  Future<void> _showCallTypeSheet() async {
    if (!_canStartCall()) {
      _showSnackBar(_isRu ? 'Звонок недоступен' : 'Call unavailable');
      return;
    }
    final selectedVideo = await showCallTypePickerSheet(
      context: context,
      isRussian: _isRu,
    );
    if (selectedVideo == null || !mounted) return;
    await _startCall(video: selectedVideo);
  }

  Future<void> _startCall({required bool video}) async {
    final currentUserId = _currentUserId.trim();
    final chatType = widget.chat.type.trim().toLowerCase();
    if (chatType == 'group') {
      if (currentUserId.isEmpty ||
          (widget.chat.participantIds.isNotEmpty &&
              !widget.chat.participantIds.contains(currentUserId))) {
        _showSnackBar(_isRu ? 'Звонок недоступен' : 'Call unavailable');
        return;
      }
      if (_isRecording || _recorder != null) {
        await _cancelRecording();
      }
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              GroupCallScreen(chat: widget.chat, video: video, notify: true),
        ),
      );
      return;
    }

    final peerId = widget.chat.getPeerId(currentUserId).trim();
    if (!widget.chat.canStartCall(currentUserId) || peerId.isEmpty) {
      _showSnackBar(_isRu ? 'Звонок недоступен' : 'Call unavailable');
      return;
    }
    if (_isRecording || _recorder != null) {
      await _cancelRecording();
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            CallScreen(chat: widget.chat, peerId: peerId, isVideo: video),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 🔝 AppBar
  // ─────────────────────────────────────────────
  Widget _buildHeaderAvatar() {
    final groupLike =
        widget.chat.type == 'group' || widget.chat.type == 'channel';
    final hasOwnAvatar =
        widget.chat.avatarUrl != null && widget.chat.avatarUrl!.isNotEmpty;
    if (!groupLike || hasOwnAvatar || widget.chat.isSavedMessages) {
      return Avatar(
        url: widget.chat.avatarUrl,
        name: widget.chat.name,
        radius: 20,
      );
    }

    final people = widget.chat.participants
        .map(
          (p) => (
            url: (p['avatar_url'] ?? p['avatarUrl'])?.toString(),
            name:
                p['display_name']?.toString() ??
                p['username']?.toString() ??
                widget.chat.name,
          ),
        )
        .where((p) => (p.url ?? '').isNotEmpty || p.name.trim().isNotEmpty)
        .take(4)
        .toList();
    if (people.length < 2) {
      return Avatar(name: widget.chat.name, radius: 20);
    }

    final bg = Theme.of(context).scaffoldBackgroundColor;
    final positions = people.length >= 4
        ? const [
            (left: 0.0, top: 0.0, radius: 11.5),
            (left: 20.0, top: 0.0, radius: 11.5),
            (left: 0.0, top: 20.0, radius: 11.5),
            (left: 20.0, top: 20.0, radius: 11.5),
          ]
        : people.length == 3
        ? const [
            (left: 8.5, top: 0.0, radius: 12.5),
            (left: 1.0, top: 18.0, radius: 12.5),
            (left: 18.0, top: 18.0, radius: 12.5),
          ]
        : const [
            (left: 3.0, top: 4.0, radius: 14.0),
            (left: 17.0, top: 17.0, radius: 14.0),
          ];

    return SizedBox(
      width: 40,
      height: 40,
      child: Stack(
        children: [
          for (var i = 0; i < positions.length; i++)
            Positioned(
              left: positions[i].left,
              top: positions[i].top,
              child: _HeaderParticipantAvatar(
                url: people[i].url,
                name: people[i].name,
                radius: positions[i].radius,
                borderColor: bg,
              ),
            ),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildMessageSelectionAppBar(bool isRu, bool isDark) {
    final count = _selectedMessageIds.length;
    return AppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: 64,
      leadingWidth: 56,
      leading: Center(
        child: NativeLiquidGlassIconButton(
          symbol: 'xmark',
          fallbackIcon: CupertinoIcons.xmark,
          tooltip: isRu ? 'Отменить выбор' : 'Cancel selection',
          onPressed: _clearMessageSelection,
          size: 42,
        ),
      ),
      title: Text(
        isRu ? 'Выбрано: $count' : 'Selected: $count',
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
      ),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      actions: [
        NativeLiquidGlassIconButton(
          symbol: 'doc.on.doc',
          fallbackIcon: CupertinoIcons.doc_on_doc,
          tooltip: isRu ? 'Скопировать' : 'Copy',
          onPressed:
              _selectedMessages.any((message) => message.text.trim().isNotEmpty)
              ? _copySelectedMessages
              : null,
          size: 40,
        ),
        const SizedBox(width: 6),
        if (count == 1) ...[
          NativeLiquidGlassIconButton(
            symbol: 'arrowshape.turn.up.right',
            fallbackIcon: CupertinoIcons.arrowshape_turn_up_right,
            tooltip: isRu ? 'Переслать' : 'Forward',
            onPressed: _forwardSelectedMessage,
            size: 40,
          ),
          const SizedBox(width: 6),
          NativeLiquidGlassIconButton(
            symbol: 'trash',
            fallbackIcon: CupertinoIcons.trash,
            tooltip: isRu ? 'Удалить' : 'Delete',
            onPressed: _openDeleteForSelectedMessage,
            size: 40,
            tintColor: const Color(0xFFFF453A),
          ),
        ],
        const SizedBox(width: 8),
      ],
    );
  }

  PreferredSizeWidget _buildAppBar(bool isRu, bool isDark) {
    String subtitle = '';
    final activeTransfers = _activeChatTransferPresentations();
    if (activeTransfers.isEmpty && widget.chat.isSavedMessages) {
      subtitle = isRu ? 'только вы' : 'only you';
    } else if (activeTransfers.isEmpty && widget.chat.type == 'channel') {
      final n = widget.chat.participantIds.length;
      if (n > 0) subtitle = isRu ? '$n подписчиков' : '$n subscribers';
    } else if (activeTransfers.isEmpty && widget.chat.type == 'group') {
      final n = widget.chat.participantIds.length;
      if (n > 0) subtitle = isRu ? '$n участников' : '$n members';
    } else if (activeTransfers.isEmpty &&
        (widget.chat.type == 'personal' || widget.chat.type == 'private')) {
      subtitle = telegramPresenceStatus(
        isOnline: _isPeerOnline,
        lastSeen: _peerLastSeen,
        isTyping: _peerIsTyping,
        isRussian: isRu,
      );
    } else if (activeTransfers.isEmpty && _isLoadingFromServer) {
      subtitle = isRu ? 'обновление...' : 'updating...';
    }
    final canStartCall = _canStartCall();
    return AppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: 64,
      leadingWidth: 52,
      leading: Padding(
        padding: const EdgeInsets.only(left: 6, right: 6),
        child: Center(
          child: NativeLiquidGlassIconButton(
            symbol: 'chevron.backward',
            fallbackIcon: Icons.arrow_back_ios_new_rounded,
            tooltip: isRu ? 'Назад' : 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
            size: 40,
          ),
        ),
      ),
      titleSpacing: 0,
      title: GestureDetector(
        onTap: activeTransfers.isEmpty
            ? _openPeerProfile
            : () => unawaited(_openActiveChatTransferSheet()),
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: 48,
          child: Stack(
            fit: StackFit.expand,
            children: [
              NativeLiquidGlassSurface(
                height: 48,
                borderRadius: BorderRadius.circular(24),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
                child: Row(
                  children: [
                    _buildHeaderAvatar(),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  widget.chat.name,
                                  maxLines: 1,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.2,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (_isMuted) ...[
                                const SizedBox(width: 5),
                                Icon(
                                  Icons.notifications_off_outlined,
                                  size: 14,
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black45,
                                ),
                              ],
                            ],
                          ),
                          if (activeTransfers.isNotEmpty)
                            ChatTransferHeaderStatus(
                              transfers: activeTransfers,
                              isRussian: isRu,
                              onTap: () =>
                                  unawaited(_openActiveChatTransferSheet()),
                              textStyle: TextStyle(
                                height: 1.05,
                                fontSize: 11.5,
                                color: NexusColorTokens.blue,
                                fontWeight: FontWeight.w600,
                              ),
                            )
                          else if (subtitle.isNotEmpty)
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: Text(
                                subtitle,
                                key: ValueKey(subtitle),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  height: 1.05,
                                  fontSize: 12,
                                  color: _peerIsTyping
                                      ? const Color(0xFF0A84FF)
                                      : _isPeerOnline
                                      ? const Color(0xFF30D158)
                                      : (isDark
                                            ? Colors.white54
                                            : Colors.black45),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      actions: [
        Padding(
          padding: const EdgeInsets.only(left: 6, right: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.chat.isPersonalOrSecret) ...[
                NativeLiquidGlassIconButton(
                  symbol: 'magnifyingglass',
                  fallbackIcon: Icons.search_rounded,
                  tooltip: isRu ? 'Поиск сообщений' : 'Search messages',
                  onPressed: _showMessageSearchSheet,
                  size: 40,
                ),
                const SizedBox(width: 6),
              ],
              if (canStartCall) ...[
                NativeLiquidGlassIconButton(
                  symbol: 'phone.fill',
                  fallbackIcon: Icons.call_rounded,
                  tooltip: isRu ? 'Звонок' : 'Call',
                  onPressed: _showCallTypeSheet,
                  size: 40,
                ),
                const SizedBox(width: 6),
              ],
              NativeLiquidGlassIconButton(
                symbol: 'ellipsis',
                fallbackIcon: Icons.more_horiz_rounded,
                tooltip: isRu ? 'Ещё' : 'More',
                onPressed: () => _openActionsSheet(isRu),
                size: 40,
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _openActionsSheet(bool isRu) {
    HapticFeedback.lightImpact();
    final isPersonal = widget.chat.isPersonalOrSecret;
    final isChannel = widget.chat.type == 'channel';
    ChatActionsSheet.show(
      context,
      chat: widget.chat,
      currentUserId: _currentUserId,
      isRussian: isRu,
      onProfile: isPersonal && !widget.chat.isSavedMessages
          ? _openPeerProfile
          : null,
      onInfo: isPersonal ? null : _openPeerProfile,
      onManage: (widget.chat.myRole == 'owner' || widget.chat.myRole == 'admin')
          ? _openChannelAdmin
          : null,
      onShare: isChannel ? _shareChannel : null,
      onClearHistory: _showClearHistoryMenu,
      onMuteChanged: (muted) {
        if (mounted) setState(() => _isMuted = muted);
      },
      onHiddenChanged: (hidden) {
        if (!mounted) return;
        if (hidden && Navigator.canPop(context)) Navigator.pop(context);
      },
      onChatRemoved: () {
        if (!mounted) return;
        if (Navigator.canPop(context)) Navigator.pop(context);
      },
    );
  }

  // ─────────────────────────────────────────────
  // 📜 Message List
  // ─────────────────────────────────────────────
}
