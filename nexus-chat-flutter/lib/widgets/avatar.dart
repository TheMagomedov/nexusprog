import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

class Avatar extends StatelessWidget {
  final String? url;
  final String name;
  final double radius;
  final String? cacheKey;
  final VoidCallback? onTap;

  const Avatar({
    super.key,
    this.url,
    required this.name,
    this.radius = 28,
    this.cacheKey,
    this.onTap,
  });

  bool get _isNetworkUrl =>
      url != null &&
      url!.isNotEmpty &&
      (url!.startsWith('http://') || url!.startsWith('https://'));

  bool get _isFileUrl =>
      url != null && url!.isNotEmpty && !url!.startsWith('http');

  String get _initials {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(' ');
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return trimmed[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final avatar = ClipOval(
      child: SizedBox(
        width: radius * 2,
        height: radius * 2,
        child: _buildImage(),
      ),
    );

    if (onTap != null) {
      return GestureDetector(onTap: onTap, child: avatar);
    }
    return avatar;
  }

  Widget _buildImage() {
    if (_isNetworkUrl) {
      return CachedNetworkImage(
        imageUrl: url!,
        cacheKey: cacheKey ?? url!,
        fit: BoxFit.cover,
        placeholder: (_, _) => _buildInitials(),
        errorWidget: (_, _, _) => _buildInitials(),
      );
    }

    if (_isFileUrl) {
      final file = File(url!);
      if (file.existsSync()) {
        return Image.file(
          file,
          fit: BoxFit.cover,
          key: ValueKey(url),
          errorBuilder: (_, _, _) => _buildInitials(),
        );
      }
    }

    return _buildInitials();
  }

  /// Возвращает палитру цвета для имени, чтобы внешний UI мог
  /// окрасить баннер/фон под аватарку.
  static List<Color> colorsFor(String name) {
    final trimmed = name.trim();
    final ch = trimmed.isEmpty ? 0 : trimmed[0].toUpperCase().codeUnitAt(0);
    return _palette[ch % _palette.length];
  }

  /// Уникальный цвет (градиент) для каждой буквы. Берём первую букву
  /// инициалов и индексируем палитру — чтобы у одного и того же имени
  /// всегда был один и тот же цвет.
  static const List<List<Color>> _palette = [
    [Color(0xFFFF6B6B), Color(0xFFEE5A6F)], // красный
    [Color(0xFFFEA47F), Color(0xFFE17055)], // персик
    [Color(0xFFFFD93D), Color(0xFFF9A825)], // жёлтый
    [Color(0xFF6BCB77), Color(0xFF2E7D32)], // зелёный
    [Color(0xFF4ECDC4), Color(0xFF00897B)], // бирюза
    [Color(0xFF4D96FF), Color(0xFF1E88E5)], // синий
    [Color(0xFF845EC2), Color(0xFF5E35B1)], // фиолет
    [Color(0xFFFF6FB5), Color(0xFFD81B60)], // розовый
    [Color(0xFF26C6DA), Color(0xFF00838F)], // голубой
    [Color(0xFFFFA000), Color(0xFFEF6C00)], // оранжевый
    [Color(0xFF8D6E63), Color(0xFF5D4037)], // коричневый
    [Color(0xFF7CB342), Color(0xFF558B2F)], // оливка
    [Color(0xFFEF5350), Color(0xFFC62828)], // алый
    [Color(0xFF26A69A), Color(0xFF00695C)], // изумруд
    [Color(0xFFAB47BC), Color(0xFF7B1FA2)], // пурпур
    [Color(0xFF42A5F5), Color(0xFF1565C0)], // лазурь
  ];

  List<Color> get _colorForLetter {
    final ch = _initials.isNotEmpty ? _initials.codeUnitAt(0) : 0;
    return _palette[ch % _palette.length];
  }

  Widget _buildInitials() {
    final colors = _colorForLetter;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        _initials,
        style: TextStyle(
          fontSize: radius * 0.7,
          color: Colors.white,
          fontWeight: FontWeight.bold,
          shadows: const [
            Shadow(color: Colors.black26, blurRadius: 2, offset: Offset(0, 1)),
          ],
        ),
      ),
    );
  }

  // Открыть аватарку в полный экран
  static void openFullscreen(BuildContext context, String? url, String name) {
    if (url == null || url.isEmpty) return;
    final bool isNetwork =
        url.startsWith('http://') || url.startsWith('https://');
    final bool isFile = !isNetwork;

    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (ctx, anim, _) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            iconTheme: const IconThemeData(color: Colors.white),
            elevation: 0,
            title: Text(
              name,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
          body: GestureDetector(
            onTap: () => Navigator.of(ctx).pop(),
            child: Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 4.0,
                child: isNetwork
                    ? CachedNetworkImage(
                        imageUrl: url,
                        fit: BoxFit.contain,
                        placeholder: (_, _) => const CircularProgressIndicator(
                          color: Colors.white,
                        ),
                        errorWidget: (_, _, _) => const Icon(
                          Icons.broken_image,
                          color: Colors.white54,
                          size: 80,
                        ),
                      )
                    : isFile && File(url).existsSync()
                    ? Image.file(File(url), fit: BoxFit.contain)
                    : const Icon(
                        Icons.broken_image,
                        color: Colors.white54,
                        size: 80,
                      ),
              ),
            ),
          ),
        ),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }
}
