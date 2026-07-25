import 'dart:io';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/qr_profile_service.dart';
import '../widgets/avatar.dart';
import '../widgets/liquid_glass_controls.dart';
import '../widgets/native_liquid_glass_controls.dart';
import 'chat_screen.dart';
import 'user_profile_screen.dart';

const _qrColors = <({String nameRu, String nameEn, String hex, Color color})>[
  (
    nameRu: 'Синий',
    nameEn: 'Blue',
    hex: QrProfileService.blue,
    color: Color(0xFF102A9F),
  ),
  (
    nameRu: 'Зелёный',
    nameEn: 'Green',
    hex: QrProfileService.green,
    color: Color(0xFF087D68),
  ),
  (
    nameRu: 'Голубой',
    nameEn: 'Light blue',
    hex: QrProfileService.lightBlue,
    color: Color(0xFF0869D8),
  ),
  (
    nameRu: 'Розовый',
    nameEn: 'Pink',
    hex: QrProfileService.pink,
    color: Color(0xFFB4155B),
  ),
];

class QrProfileScreen extends StatefulWidget {
  const QrProfileScreen({
    super.key,
    required this.userId,
    required this.displayName,
    this.username,
    this.avatarUrl,
  });

  final String userId;
  final String displayName;
  final String? username;
  final String? avatarUrl;

  @override
  State<QrProfileScreen> createState() => _QrProfileScreenState();
}

class _QrProfileScreenState extends State<QrProfileScreen> {
  static const _channel = MethodChannel('com.nexus.nexus_chat/system');

  final Map<String, Future<Uint8List>> _renderRequests = {};
  int _selectedColor = 0;
  bool _sharing = false;
  bool _handlingScan = false;

  String get _payload => QrProfileService.profileWebLink(widget.userId);

  String get _usernameLabel {
    var value = widget.username?.trim() ?? '';
    if (value.startsWith('@')) value = value.substring(1).trim();
    if (value.isEmpty) {
      value = widget.displayName.trim().replaceAll(RegExp(r'\s+'), '_');
    }
    if (value.isEmpty) value = widget.userId.trim();
    return '@$value';
  }

  bool get _isRussian => Localizations.localeOf(context).languageCode == 'ru';

  Future<Uint8List> _qrForColor(int index) {
    final color = _qrColors[index];
    final key = '$_payload|${color.hex}';
    return _renderRequests.putIfAbsent(key, () async {
      final data = await _channel.invokeMethod<Uint8List>('renderProfileQr', {
        'payload': _payload,
        'color': color.hex,
      });
      if (data == null || data.isEmpty) {
        throw const FormatException('Empty QR image');
      }
      return data;
    });
  }

  void _retryQr() {
    final selected = _qrColors[_selectedColor];
    _renderRequests.remove('$_payload|${selected.hex}');
    setState(() {});
  }

  Future<void> _share() async {
    if (_sharing) return;
    HapticFeedback.selectionClick();
    setState(() => _sharing = true);
    final items = <String>[
      _payload,
      QrProfileService.profileDeepLink(widget.userId),
    ];
    try {
      if (Platform.isIOS) {
        await _channel.invokeMethod<bool>('shareProfileLinks', {
          'items': items,
        });
      } else {
        await Clipboard.setData(ClipboardData(text: items.join('\n')));
        if (mounted) {
          _showMessage(_isRussian ? 'Ссылки скопированы' : 'Links copied');
        }
      }
    } on PlatformException catch (_) {
      if (mounted) {
        _showMessage(
          _isRussian
              ? 'Не удалось открыть меню «Поделиться»'
              : 'Could not open the share sheet',
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _scan() async {
    if (_handlingScan) return;
    final scannerRoute = MaterialPageRoute<String>(
      fullscreenDialog: true,
      builder: (_) => NexusQrScannerScreen(isRussian: _isRussian),
    );
    final raw = await Navigator.push<String>(context, scannerRoute);
    await scannerRoute.completed;
    if (!mounted || raw == null) return;
    final target = QrProfileService.parse(raw);
    if (target.type == NexusQrTargetType.unsupported) {
      _showMessage(
        _isRussian
            ? 'QR-код не поддерживается Nexus'
            : 'This QR code is not supported by Nexus',
      );
      return;
    }

    setState(() => _handlingScan = true);
    final auth = context.read<AuthService>();
    final service = ChatService(authService: auth);
    try {
      if (target.type == NexusQrTargetType.profile) {
        if (target.value == auth.currentUser?.id) {
          _showMessage(_isRussian ? 'Это ваш QR-код' : 'This is your QR code');
          return;
        }
        final user = await service.getUserById(target.value);
        if (!mounted) return;
        if (user == null) {
          _showMessage(
            _isRussian
                ? 'Не удалось открыть профиль'
                : 'Could not open this profile',
          );
          return;
        }
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => UserProfileScreen(
              userId: user.id,
              userName: user.displayName.isNotEmpty
                  ? user.displayName
                  : user.username,
              avatarUrl: user.avatarUrl,
            ),
          ),
        );
        return;
      }

      final joined = await service.joinByCode(target.value);
      if (!mounted) return;
      if (joined.pending) {
        _showMessage(
          joined.message ?? (_isRussian ? 'Заявка отправлена' : 'Request sent'),
        );
      } else if (joined.chat != null) {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ChatScreen(chat: joined.chat!)),
        );
      }
    } catch (_) {
      if (mounted) {
        _showMessage(
          _isRussian
              ? 'Не удалось обработать QR-код'
              : 'Could not process this QR code',
        );
      }
    } finally {
      if (mounted) setState(() => _handlingScan = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = _qrColors[_selectedColor];
    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF0D0E13)
          : const Color(0xFFF3F4F7),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontal = constraints.maxWidth < 360 ? 14.0 : 20.0;
            final qrSize = (constraints.maxWidth - horizontal * 2 - 48).clamp(
              214.0,
              286.0,
            );
            return Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 6),
                  child: Row(
                    children: [
                      Semantics(
                        label: _isRussian ? 'Закрыть' : 'Close',
                        button: true,
                        child: ExcludeSemantics(
                          child: LiquidGlassCloseButton(
                            tooltip: _isRussian ? 'Закрыть' : 'Close',
                            onPressed: () => Navigator.maybePop(context),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          _isRussian ? 'QR-код' : 'QR code',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.35,
                              ),
                        ),
                      ),
                      const SizedBox(width: 44),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      horizontal,
                      12,
                      horizontal,
                      22,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 430),
                        child: Column(
                          children: [
                            _QrProfileCard(
                              key: const ValueKey('profile-qr-card'),
                              qrSize: qrSize,
                              displayName: widget.displayName,
                              usernameLabel: _usernameLabel,
                              avatarUrl: widget.avatarUrl,
                              accent: selected.color,
                              qrFuture: _qrForColor(_selectedColor),
                              qrSemanticLabel: _isRussian
                                  ? 'QR-код профиля ${widget.displayName}'
                                  : '${widget.displayName} profile QR code',
                              retryLabel: _isRussian ? 'Повторить' : 'Retry',
                              onRetry: _retryQr,
                            ),
                            const SizedBox(height: 17),
                            Text(
                              _isRussian
                                  ? 'Покажите этот код, чтобы открыть ваш профиль'
                                  : 'Show this code to open your profile',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: isDark
                                        ? Colors.white60
                                        : Colors.black54,
                                    height: 1.25,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                            const SizedBox(height: 18),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: List.generate(_qrColors.length, (
                                index,
                              ) {
                                final item = _qrColors[index];
                                final isSelected = index == _selectedColor;
                                final name = _isRussian
                                    ? item.nameRu
                                    : item.nameEn;
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: Semantics(
                                    button: true,
                                    selected: isSelected,
                                    label: _isRussian
                                        ? '$name цвет QR-кода'
                                        : '$name QR color',
                                    child: ExcludeSemantics(
                                      child: GestureDetector(
                                        onTap: () {
                                          if (index == _selectedColor) return;
                                          HapticFeedback.selectionClick();
                                          setState(
                                            () => _selectedColor = index,
                                          );
                                        },
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 180,
                                          ),
                                          width: 48,
                                          height: 48,
                                          padding: const EdgeInsets.all(5),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: isSelected
                                                  ? (isDark
                                                        ? Colors.white
                                                        : const Color(
                                                            0xFF17171B,
                                                          ))
                                                  : Colors.transparent,
                                              width: 2,
                                            ),
                                          ),
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              color: item.color,
                                              shape: BoxShape.circle,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: item.color.withValues(
                                                    alpha: 0.30,
                                                  ),
                                                  blurRadius: 10,
                                                ),
                                              ],
                                            ),
                                            child: isSelected
                                                ? const Icon(
                                                    CupertinoIcons.check_mark,
                                                    color: Colors.white,
                                                    size: 21,
                                                  )
                                                : null,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ),
                            const SizedBox(height: 22),
                            _QrGlassAction(
                              semanticsLabel: _isRussian
                                  ? 'Поделиться'
                                  : 'Share',
                              icon: CupertinoIcons.share,
                              label: _isRussian ? 'Поделиться' : 'Share',
                              onPressed: _sharing ? null : _share,
                              prominent: true,
                            ),
                            const SizedBox(height: 10),
                            _QrGlassAction(
                              semanticsLabel: _isRussian
                                  ? 'Сканировать QR-код'
                                  : 'Scan QR code',
                              icon: CupertinoIcons.viewfinder,
                              label: _isRussian
                                  ? 'Сканировать QR-код'
                                  : 'Scan QR code',
                              onPressed: _handlingScan ? null : _scan,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _QrProfileCard extends StatelessWidget {
  const _QrProfileCard({
    super.key,
    required this.qrSize,
    required this.displayName,
    required this.usernameLabel,
    required this.avatarUrl,
    required this.accent,
    required this.qrFuture,
    required this.qrSemanticLabel,
    required this.retryLabel,
    required this.onRetry,
  });

  final double qrSize;
  final String displayName;
  final String usernameLabel;
  final String? avatarUrl;
  final Color accent;
  final Future<Uint8List> qrFuture;
  final String qrSemanticLabel;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    const avatarRadius = 36.0;
    const cardTop = 38.0;
    final usernameHeight = MediaQuery.textScalerOf(context).scale(18) * 1.15;
    return SizedBox(
      width: qrSize + 48,
      height: qrSize + 109 + usernameHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: cardTop,
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              key: const ValueKey('profile-qr-white-card'),
              padding: const EdgeInsets.fromLTRB(18, 44, 18, 16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(31),
                border: Border.all(color: Colors.white, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.20),
                    blurRadius: 34,
                    spreadRadius: 1,
                    offset: const Offset(0, 15),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.22),
                    blurRadius: 28,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: Column(
                children: [
                  SizedBox.square(
                    dimension: qrSize,
                    child: FutureBuilder<Uint8List>(
                      future: qrFuture,
                      builder: (context, snapshot) {
                        final bytes = snapshot.data;
                        if (bytes != null && bytes.isNotEmpty) {
                          return Semantics(
                            image: true,
                            label: qrSemanticLabel,
                            child: Image.memory(
                              key: const ValueKey('profile-qr-image'),
                              bytes,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.none,
                              gaplessPlayback: true,
                            ),
                          );
                        }
                        if (snapshot.hasError) {
                          return Center(
                            child: Semantics(
                              liveRegion: true,
                              child: TextButton.icon(
                                onPressed: onRetry,
                                style: TextButton.styleFrom(
                                  foregroundColor: accent,
                                ),
                                icon: const Icon(
                                  CupertinoIcons.arrow_clockwise,
                                  size: 20,
                                ),
                                label: Text(retryLabel),
                              ),
                            ),
                          );
                        }
                        return Center(
                          child: CircularProgressIndicator(
                            color: accent,
                            strokeWidth: 3,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    usernameLabel,
                    key: const ValueKey('profile-qr-username'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: accent,
                      fontSize: 18,
                      height: 1.15,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.25,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                key: const ValueKey('profile-qr-avatar-badge'),
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.98),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.30),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: accent, width: 2),
                  ),
                  child: Avatar(
                    url: avatarUrl,
                    name: displayName,
                    radius: avatarRadius,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QrGlassAction extends StatelessWidget {
  const _QrGlassAction({
    required this.semanticsLabel,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.prominent = false,
  });

  final String semanticsLabel;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final color = prominent ? Theme.of(context).colorScheme.primary : null;
    final scaledFontSize = MediaQuery.textScalerOf(context).scale(16);
    final actionHeight = (scaledFontSize * 2 * 1.12 + 20).clamp(54.0, 140.0);
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticsLabel,
      child: ExcludeSemantics(
        child: SizedBox(
          width: double.infinity,
          height: actionHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              NativeLiquidGlassSurface(
                height: actionHeight,
                borderRadius: BorderRadius.circular(actionHeight / 2),
              ),
              if (prominent)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: color?.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(actionHeight / 2),
                    ),
                  ),
                ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onPressed,
                  borderRadius: BorderRadius.circular(actionHeight / 2),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          icon,
                          size: 21,
                          color: prominent ? Colors.white : null,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: prominent ? Colors.white : null,
                              fontSize: 16,
                              height: 1.12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NexusQrScannerScreen extends StatefulWidget {
  const NexusQrScannerScreen({super.key, required this.isRussian});

  final bool isRussian;

  @override
  State<NexusQrScannerScreen> createState() => _NexusQrScannerScreenState();
}

class _NexusQrScannerScreenState extends State<NexusQrScannerScreen> {
  late final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;

  Future<void> _handleDetect(BarcodeCapture capture) async {
    if (_handled) return;
    final value = capture.barcodes
        .map((barcode) => barcode.rawValue?.trim() ?? '')
        .firstWhere((item) => item.isNotEmpty, orElse: () => '');
    if (value.isEmpty) return;
    _handled = true;
    HapticFeedback.selectionClick();
    await _controller.stop();
    if (mounted) Navigator.pop(context, value);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _handleDetect),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.70),
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.82),
                  ],
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              width: 274,
              height: 274,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(34),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.82),
                  width: 3,
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
              child: Column(
                children: [
                  Row(
                    children: [
                      Semantics(
                        button: true,
                        label: widget.isRussian ? 'Закрыть' : 'Close',
                        child: _ScannerCloseButton(
                          onTap: () => Navigator.pop(context),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          widget.isRussian ? 'Сканировать' : 'Scan',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                  const Spacer(),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 16,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.42),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                        child: Text(
                          widget.isRussian
                              ? 'Наведите камеру на QR профиля или приглашения'
                              : 'Point the camera at a profile or invitation QR',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            height: 1.25,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScannerCloseButton extends StatelessWidget {
  const _ScannerCloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: Colors.black.withValues(alpha: 0.42),
          child: InkWell(
            onTap: onTap,
            child: const SizedBox(
              width: 48,
              height: 48,
              child: Icon(CupertinoIcons.xmark, color: Colors.white, size: 25),
            ),
          ),
        ),
      ),
    );
  }
}
