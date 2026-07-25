part of 'settings_screen.dart';

class _SingleLineEditDialog extends StatefulWidget {
  const _SingleLineEditDialog({
    required this.title,
    required this.labelText,
    required this.cancelLabel,
    required this.saveLabel,
    required this.initial,
  });

  final String title;
  final String labelText;
  final String cancelLabel;
  final String saveLabel;
  final String initial;

  @override
  State<_SingleLineEditDialog> createState() => _SingleLineEditDialogState();
}

class _SingleLineEditDialogState extends State<_SingleLineEditDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        widget.title,
        style: TextStyle(color: isDark ? Colors.white : Colors.black87),
      ),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        style: TextStyle(color: isDark ? Colors.white : Colors.black87),
        decoration: InputDecoration(
          labelText: widget.labelText,
          labelStyle: TextStyle(
            color: isDark ? Colors.white60 : Colors.black54,
          ),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: Colors.blue.shade300),
          ),
          focusedBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: Colors.blue, width: 2),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: Text(widget.saveLabel),
        ),
      ],
    );
  }
}

class _CustomStatusDialog extends StatefulWidget {
  const _CustomStatusDialog({required this.initial});
  final String initial;

  @override
  State<_CustomStatusDialog> createState() => _CustomStatusDialogState();
}

class _CustomStatusDialogState extends State<_CustomStatusDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        tr(context, 'Свой статус', 'Custom status'),
        style: TextStyle(color: isDark ? Colors.white : Colors.black87),
      ),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLength: 64,
        style: TextStyle(color: isDark ? Colors.white : Colors.black87),
        decoration: InputDecoration(
          hintText: tr(
            context,
            'Например: 🌴 На пляже',
            'Example: 🌴 At the beach',
          ),
          hintStyle: TextStyle(color: isDark ? Colors.white38 : Colors.black38),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.blue.shade300),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Colors.blue, width: 2),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr(context, 'Отмена', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: Text(tr(context, 'Сохранить', 'Save')),
        ),
      ],
    );
  }
}

class _BioEditDialog extends StatefulWidget {
  const _BioEditDialog({required this.initial});
  final String initial;

  @override
  State<_BioEditDialog> createState() => _BioEditDialogState();
}

class _BioEditDialogState extends State<_BioEditDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        tr(context, 'О себе', 'Bio'),
        style: TextStyle(color: isDark ? Colors.white : Colors.black87),
      ),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLines: 4,
        maxLength: 300,
        style: TextStyle(color: isDark ? Colors.white : Colors.black87),
        decoration: InputDecoration(
          hintText: tr(
            context,
            'Расскажите о себе...',
            'Tell people about yourself...',
          ),
          hintStyle: TextStyle(color: isDark ? Colors.white38 : Colors.black38),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.blue.shade300),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Colors.blue, width: 2),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr(context, 'Отмена', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: Text(tr(context, 'Сохранить', 'Save')),
        ),
      ],
    );
  }
}

class _ProfileBanner extends StatelessWidget {
  const _ProfileBanner({
    required this.avatarUrl,
    required this.name,
    required this.isDark,
  });

  final String? avatarUrl;
  final String name;
  final bool isDark;

  bool get _hasNetwork =>
      avatarUrl != null &&
      avatarUrl!.isNotEmpty &&
      (avatarUrl!.startsWith('http://') || avatarUrl!.startsWith('https://'));

  bool get _hasFile =>
      avatarUrl != null &&
      avatarUrl!.isNotEmpty &&
      !avatarUrl!.startsWith('http');

  @override
  Widget build(BuildContext context) {
    if (_hasNetwork || _hasFile) {
      return Stack(
        fit: StackFit.expand,
        children: [
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Transform.scale(scale: 1.12, child: _avatarBackground()),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withAlpha(isDark ? 120 : 65),
                  Colors.black.withAlpha(isDark ? 150 : 85),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final base = Avatar.colorsFor(name);
    final colors = isDark
        ? base
              .map(
                (c) =>
                    Color.alphaBlend(Colors.black.withValues(alpha: 0.35), c),
              )
              .toList()
        : base;

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: _fallback(),
    );
  }

  Widget _avatarBackground() {
    if (_hasNetwork) {
      return CachedNetworkImage(
        imageUrl: avatarUrl!,
        fit: BoxFit.cover,
        errorWidget: (_, _, _) => _fallback(),
      );
    }
    if (_hasFile) {
      return Image.file(
        File(avatarUrl!),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }
    return _fallback();
  }

  Widget _fallback() {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: Avatar.colorsFor(name),
        ),
      ),
    );
  }
}
