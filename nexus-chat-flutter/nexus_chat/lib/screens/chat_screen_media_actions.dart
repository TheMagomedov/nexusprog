// ignore_for_file: invalid_use_of_protected_member
part of 'chat_screen.dart';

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
        const RecordConfig(encoder: AudioEncoder.aacLc),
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
    final picked = await picker.pickImage(source: source, imageQuality: 85);
    if (picked == null) return;
    final confirmed = await _confirmMediaBeforeSend(
      File(picked.path),
      isVideo: false,
    );
    if (!confirmed) return;
    _uploadAndSendFile(
      File(picked.path),
      type: 'image',
      mimeType: 'image/jpeg',
    );
  }

  Future<void> _pickAndSendVideo() async {
    final picker = ImagePicker();
    final picked = await picker.pickVideo(
      source: ImageSource.gallery,
      maxDuration: const Duration(minutes: 10),
    );
    if (picked == null) return;
    final confirmed = await _confirmMediaBeforeSend(
      File(picked.path),
      isVideo: true,
    );
    if (!confirmed) return;
    _uploadAndSendFile(File(picked.path), type: 'video', mimeType: 'video/mp4');
  }

  Future<bool> _confirmMediaBeforeSend(
    File file, {
    required bool isVideo,
  }) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _MediaSendPreviewPage(file: file, isVideo: isVideo),
      ),
    );
    return result == true;
  }

  /// Выбрать произвольный файл (PDF, документ, архив и т.п.) и отправить.
  Future<void> _pickAndSendFile() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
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

    final picked = result.files.first;
    final path = picked.path;
    if (path == null || path.isEmpty) {
      _showSnackBar('Не удалось получить путь к файлу', isError: true);
      return;
    }

    final ext = picked.extension?.toLowerCase() ?? '';
    final mime = _mimeFromExt(ext);

    debugPrint(
      '📎 _pickAndSendFile: name=${picked.name} '
      'size=${picked.size} ext=$ext mime=$mime',
    );

    _uploadAndSendFile(
      File(path),
      type: 'file',
      mimeType: mime,
      displayName: picked.name,
      sizeBytes: picked.size,
    );
  }

  String _mimeFromExt(String ext) {
    switch (ext) {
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
      case 'apk':
        return 'application/vnd.android.package-archive';
      case 'json':
        return 'application/json';
      default:
        return 'application/octet-stream';
    }
  }

  /// Запись «видеокружка» — короткое (до 30 сек) круглое видео.
  Future<void> _recordVideoCircle() async {
    try {
      final recording = await Navigator.of(context).push<VideoCircleRecording>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => const VideoCircleRecordScreen(),
        ),
      );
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
    int? duration,
    bool includeAudio = true,
  }) async {
    final tempId = 'temp_${DateTime.now().millisecondsSinceEpoch}';
    final me = _authService.currentUser;

    final tempMsg = Message(
      id: tempId,
      chatId: widget.chat.id,
      text: '',
      attachments: [
        MessageAttachment(
          url: '',
          type: type,
          name: displayName,
          size: sizeBytes,
          duration: duration,
          localPath: file.path,
        ),
      ],
      senderId: _currentUserId,
      senderName: me?.displayName ?? me?.username ?? '',
      timestamp: DateTime.now(),
      isMe: true,
      status: MessageStatus.sending,
    );

    if (mounted) {
      setState(() {
        _messages = _applyGrouping([..._messages, tempMsg]);
        _messageIds.add(tempId);
        _uploadProgress[tempId] = 0;
      });
      _scrollToBottom();
    }

    try {
      // ── Шаг 1: загружаем файл ──────────────────────────────
      debugPrint('📤 Загрузка файла: type=$type path=${file.path}');
      final fileUrl = await FileService().uploadFile(
        file,
        type: type,
        mimeType: mimeType,
        includeAudio: includeAudio,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() {
            _uploadProgress[tempId] = progress.clamp(0.0, 1.0);
          });
        },
      );
      debugPrint('📤 FileService вернул fileUrl=$fileUrl');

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
                  duration: duration,
                  localPath: file.path,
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
      final dio = Dio(
        BaseOptions(
          baseUrl: ApiConfig.baseUrl,
          connectTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 60),
          sendTimeout: const Duration(seconds: 60),
          validateStatus: (s) => s != null && s < 600,
        ),
      );

      final response = await dio.post(
        '/messages/',
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
        ),
        data: {
          'chat_id': widget.chat.id,
          'text': '',
          'attachments': [
            {
              'url': fileUrl,
              'type': type,
              'name': ?displayName,
              'size': ?sizeBytes,
              'duration': ?duration,
            },
          ],
        },
      );

      debugPrint(
        '📥 /messages/ ответ: ${response.statusCode} | ${response.data}',
      );

      if (!mounted) return;

      if (response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300) {
        dynamic rawData = response.data;
        if (rawData is Map<String, dynamic> && rawData['message'] is Map) {
          rawData = rawData['message'];
        }

        if (rawData is Map<String, dynamic>) {
          final sent = Message.fromJson(rawData, currentUserId: _currentUserId);
          final fixed = _fixIsMe(sent).copyWith(status: MessageStatus.sent);

          setState(() {
            // ✅ Всегда удаляем temp
            _messages.removeWhere((m) => m.id == tempId);
            _messageIds.remove(tempId);
            _uploadProgress.remove(tempId);

            // ✅ Добавляем реальное только если его ещё нет
            if (!_messageIds.contains(fixed.id)) {
              _messages.add(fixed);
              _messageIds.add(fixed.id);
            } else {
              // WS уже добавил — просто обновляем статус
              final idx = _messages.indexWhere((m) => m.id == fixed.id);
              if (idx != -1) {
                _messages[idx] = _messages[idx].copyWith(
                  status: MessageStatus.sent,
                );
              }
            }
            _messages = _applyGrouping(_messages);
          });

          await MessageCacheService.addMessage(widget.chat.id, fixed);
          return;
        }
      }

      debugPrint('❌ Сервер вернул ошибку: ${response.statusCode}');
      if (mounted) {
        setState(() => _uploadProgress.remove(tempId));
        _markError(tempId);
      }
    } catch (e, stack) {
      debugPrint('❌ _uploadAndSendFile: $e\n$stack');
      if (mounted) {
        setState(() => _uploadProgress.remove(tempId));
        _markError(tempId);
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🎵 VOICE PLAYBACK
  // ═══════════════════════════════════════════════════════════
  /// Переключить play/pause для голосового сообщения.
  /// Если другое сообщение уже играет — корректно останавливает его
  /// и переходит на новое.
  Future<void> _toggleVoice(Message message) async {
    if (_voiceBusy) return; // защита от спама тапов
    if (message.attachments.isEmpty) return;
    final attachment = message.attachments.firstWhere(
      (a) => a.type == 'voice' || a.type == 'audio',
      orElse: () => message.attachments.first,
    );

    // Pause: то же сообщение, играет.
    if (_playingMessageId == message.id && _isAudioPlaying) {
      try {
        await _audioPlayer?.pause();
      } catch (_) {}
      if (mounted) setState(() => _isAudioPlaying = false);
      return;
    }

    // Resume: то же сообщение, на паузе → просто play().
    if (_playingMessageId == message.id &&
        !_isAudioPlaying &&
        _audioPlayer != null) {
      try {
        unawaited(_audioPlayer!.play());
      } catch (_) {}
      if (mounted) setState(() => _isAudioPlaying = true);
      return;
    }

    // Switch: новое сообщение → пересоздаём плеер.
    _voiceBusy = true;
    try {
      await _disposeAudioPlayer();
      _audioPlayer = AudioPlayer();

      _positionSub = _audioPlayer!.positionStream.listen((p) {
        if (!mounted) return;
        // Игнорируем нулевые/отрицательные обновления (бывают при
        // переключении трека) — они «дёргают» бегунок назад.
        if (_playingMessageId != message.id) return;
        setState(() => _playPosition = p);
      });
      _durationSub = _audioPlayer!.durationStream.listen((d) {
        if (!mounted) return;
        // Принимаем длительность только если она реально пришла
        // и больше нуля. Иначе stream даёт null/zero на старте и
        // сбрасывает уже известную длительность.
        if (d == null || d.inMilliseconds <= 0) return;
        if (_playingMessageId != message.id) return;
        setState(() => _playDuration = d);
      });
      _playerStateSub = _audioPlayer!.playerStateStream.listen((s) {
        if (!mounted) return;
        if (s.processingState == ProcessingState.completed) {
          setState(() {
            _isAudioPlaying = false;
            _playPosition = Duration.zero;
            _playingMessageId = null;
          });
        } else if (_isAudioPlaying != s.playing) {
          setState(() => _isAudioPlaying = s.playing);
        }
      });

      Duration? initialDur;
      if (attachment.url.isNotEmpty) {
        try {
          initialDur = await _audioPlayer!.setUrl(attachment.url);
        } on PlayerException catch (e) {
          debugPrint('❌ setUrl PlayerException: ${e.code} ${e.message}');
          await _failVoicePlayback('Не удалось открыть голосовое');
          return;
        } catch (e) {
          debugPrint('❌ setUrl voice failed: $e');
          await _failVoicePlayback('Не удалось загрузить аудио');
          return;
        }
      }

      // Если setUrl не вернул длительность, пробуем синхронный getter
      // плеера (для некоторых форматов так удобнее).
      initialDur ??= _audioPlayer?.duration;

      if (!mounted) return;
      final fallback = Duration(seconds: attachment.duration ?? 0);
      setState(() {
        _playingMessageId = message.id;
        _playPosition = Duration.zero;
        _playDuration = (initialDur != null && initialDur.inMilliseconds > 0)
            ? initialDur
            : fallback;
        _isAudioPlaying = true;
      });

      try {
        unawaited(_audioPlayer!.play());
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
      _playPosition = Duration.zero;
      _playDuration = Duration.zero;
      _playingMessageId = null;
    });
    _showSnackBar(message);
  }

  /// Полностью останавливает и освобождает плеер + подписки.
  Future<void> _disposeAudioPlayer() async {
    final player = _audioPlayer;
    _audioPlayer = null;
    _positionSub?.cancel();
    _durationSub?.cancel();
    _playerStateSub?.cancel();
    _positionSub = null;
    _durationSub = null;
    _playerStateSub = null;
    if (player == null) return;
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }

  /// Перемотка голосового в произвольную позицию (0..1).
  /// Если плеер ещё не запущен — стартует и сразу же делает seek.
  Future<void> _seekVoiceTo(Message message, double fraction) async {
    if (_playingMessageId != message.id) {
      await _toggleVoice(message);
      if (!mounted) return;
    }

    // Длительность: сначала из плеера, потом из attachment.
    var dur = _playDuration;
    if (dur.inMilliseconds <= 0) {
      final liveDur = _audioPlayer?.duration;
      if (liveDur != null && liveDur.inMilliseconds > 0) dur = liveDur;
    }
    if (dur.inMilliseconds <= 0) {
      final att = message.attachments.firstWhere(
        (a) => a.type == 'voice' || a.type == 'audio',
        orElse: () => message.attachments.first,
      );
      dur = Duration(seconds: att.duration ?? 0);
    }
    if (_audioPlayer == null || dur.inMilliseconds <= 0) return;

    final target = Duration(
      milliseconds: (fraction * dur.inMilliseconds).round(),
    );
    try {
      await _audioPlayer!.seek(target);
      if (mounted) setState(() => _playPosition = target);
    } catch (e) {
      debugPrint('❌ seek voice: $e');
    }
  }

  /// Формат `M:SS`, либо `H:MM:SS` для длинных голосовых.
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
    Future.delayed(const Duration(milliseconds: 80), () {
      if (!mounted) return;
      if (!_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      if (animated) {
        _scrollController.animateTo(
          max,
          duration: const Duration(milliseconds: 300),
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

  Future<void> _startAudioCall() => _startCall(video: false);
  Future<void> _startVideoCall() => _startCall(video: true);

  Future<void> _startCall({required bool video}) async {
    final peerId = widget.chat.getPeerId(_currentUserId);
    if (peerId.isEmpty) {
      _showSnackBar(_isRu ? 'Звонок недоступен' : 'Call unavailable');
      return;
    }
    // Уведомляем собеседника через REST — это запушит incoming_call ему в WS.
    String? callId;
    try {
      final start = await _chatService.startCall(
        toUserId: peerId,
        callType: video ? 'video' : 'audio',
      );
      if (start == null) {
        _showSnackBar(
          _isRu ? 'Не удалось начать звонок' : 'Failed to start call',
          isError: true,
        );
        return;
      }
      callId = start['call_id']?.toString();
    } catch (e) {
      debugPrint('⚠️ start_call notify: $e');
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CallScreen(
          chat: widget.chat,
          peerId: peerId,
          isVideo: video,
          callId: callId,
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 🔝 AppBar
  // ─────────────────────────────────────────────
  PreferredSizeWidget _buildAppBar(bool isRu, bool isDark) {
    String subtitle = '';
    if (widget.chat.type == 'channel') {
      final n = widget.chat.participantIds.length;
      if (n > 0) subtitle = isRu ? '$n подписчиков' : '$n subscribers';
    } else if (widget.chat.type == 'group') {
      final n = widget.chat.participantIds.length;
      if (n > 0) subtitle = isRu ? '$n участников' : '$n members';
    } else if (_peerIsTyping) {
      subtitle = isRu ? 'печатает...' : 'typing...';
    } else if (_isPeerOnline) {
      subtitle = isRu ? 'в сети' : 'online';
    } else if (_peerLastSeen != null) {
      subtitle =
          (isRu ? 'был(а) ' : 'last seen ') +
          _formatLastSeen(_peerLastSeen, isRu);
    } else if (_isLoadingFromServer) {
      subtitle = isRu ? 'обновление...' : 'updating...';
    }
    return AppBar(
      titleSpacing: 0,
      title: GestureDetector(
        onTap: _openPeerProfile,
        behavior: HitTestBehavior.opaque,
        child: Row(
          children: [
            Avatar(
              url: widget.chat.avatarUrl,
              name: widget.chat.name,
              radius: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          widget.chat.name,
                          style: const TextStyle(fontSize: 16),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (_isMuted) ...[
                        const SizedBox(width: 6),
                        Icon(
                          Icons.notifications_off_outlined,
                          size: 15,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ],
                    ],
                  ),
                  if (subtitle.isNotEmpty)
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      child: Text(
                        subtitle,
                        key: ValueKey(subtitle),
                        style: TextStyle(
                          fontSize: 12,
                          color: _peerIsTyping
                              ? Colors.blueAccent
                              : _isPeerOnline
                              ? Colors.greenAccent.shade400
                              : (isDark ? Colors.white54 : Colors.black45),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.search_rounded),
          tooltip: isRu ? 'Поиск сообщений' : 'Search messages',
          onPressed: _showMessageSearchSheet,
        ),
        // ── Прямые кнопки слева от меню ──
        if (widget.chat.type == 'personal' ||
            widget.chat.type == 'private') ...[
          IconButton(
            icon: const Icon(Icons.call_rounded),
            tooltip: isRu ? 'Аудиозвонок' : 'Audio call',
            onPressed: _startAudioCall,
          ),
          IconButton(
            icon: const Icon(Icons.videocam_rounded),
            tooltip: isRu ? 'Видеозвонок' : 'Video call',
            onPressed: _startVideoCall,
          ),
        ],
        IconButton(
          icon: const Icon(Icons.more_vert),
          tooltip: isRu ? 'Ещё' : 'More',
          onPressed: () => _openActionsSheet(isRu),
        ),
      ],
    );
  }

  void _openActionsSheet(bool isRu) {
    HapticFeedback.lightImpact();
    final isPersonal = widget.chat.type == 'personal';
    final isChannel = widget.chat.type == 'channel';
    ChatActionsSheet.show(
      context,
      chat: widget.chat,
      currentUserId: _currentUserId,
      isRussian: isRu,
      onProfile: isPersonal ? _openPeerProfile : null,
      onInfo: isPersonal ? null : _openPeerProfile,
      onManage: (widget.chat.myRole == 'owner' || widget.chat.myRole == 'admin')
          ? _openChannelAdmin
          : null,
      onShare: isChannel ? _shareChannel : null,
      onClearHistory: _showClearHistoryMenu,
      onMuteChanged: (muted) {
        if (mounted) setState(() => _isMuted = muted);
      },
      onChatRemoved: () {
        if (Navigator.canPop(context)) Navigator.pop(context);
      },
    );
  }

  // ─────────────────────────────────────────────
  // 📜 Message List
  // ─────────────────────────────────────────────
}
