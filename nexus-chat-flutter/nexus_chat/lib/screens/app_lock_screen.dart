import 'package:flutter/material.dart';

import '../services/app_lock_service.dart';

class AppLockGate extends StatefulWidget {
  final String userId;
  final Widget child;

  const AppLockGate({super.key, required this.userId, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  bool _enabled = false;
  bool _locked = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didUpdateWidget(covariant AppLockGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) _load(forceLock: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_enabled) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      if (mounted) setState(() => _locked = true);
    }
  }

  Future<void> _load({bool forceLock = false}) async {
    final enabled = await AppLockService.isEnabled(widget.userId);
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _locked = enabled || forceLock;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return widget.child;
    if (!_enabled || !_locked) return widget.child;
    return AppLockPrompt(
      userId: widget.userId,
      title: 'Nexus заблокирован',
      subtitle: 'Введите PIN-код',
      onUnlocked: () => setState(() => _locked = false),
    );
  }
}

class AppLockPrompt extends StatefulWidget {
  final String userId;
  final String title;
  final String subtitle;
  final VoidCallback onUnlocked;

  const AppLockPrompt({
    super.key,
    required this.userId,
    required this.title,
    required this.subtitle,
    required this.onUnlocked,
  });

  @override
  State<AppLockPrompt> createState() => _AppLockPromptState();
}

class _AppLockPromptState extends State<AppLockPrompt> {
  String _pin = '';
  bool _error = false;

  Future<void> _pushDigit(String digit) async {
    if (_pin.length >= 6) return;
    setState(() {
      _pin += digit;
      _error = false;
    });
    if (_pin.length >= 4) {
      final ok = await AppLockService.verifyPin(widget.userId, _pin);
      if (!mounted) return;
      if (ok) {
        widget.onUnlocked();
      } else if (_pin.length == 6) {
        setState(() {
          _pin = '';
          _error = true;
        });
      }
    }
  }

  void _backspace() {
    if (_pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0E1016) : const Color(0xFFF4F6FA);
    final fg = isDark ? Colors.white : Colors.black87;
    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E88E5).withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.lock_rounded,
                      color: Color(0xFF1E88E5),
                      size: 36,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: fg,
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _error ? 'Неверный PIN' : widget.subtitle,
                    style: TextStyle(
                      color: _error
                          ? Colors.redAccent
                          : (isDark ? Colors.white60 : Colors.black54),
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 24),
                  _PinDots(length: _pin.length, error: _error),
                  const SizedBox(height: 28),
                  _Keypad(onDigit: _pushDigit, onBackspace: _backspace),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AppLockSetupDialog extends StatefulWidget {
  final String userId;
  final bool enabled;

  const AppLockSetupDialog({
    super.key,
    required this.userId,
    required this.enabled,
  });

  @override
  State<AppLockSetupDialog> createState() => _AppLockSetupDialogState();
}

class _AppLockSetupDialogState extends State<AppLockSetupDialog> {
  String _pin = '';
  String? _firstPin;
  String? _error;

  Future<void> _pushDigit(String digit) async {
    if (_pin.length >= 6) return;
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (_pin.length < 4) return;
    if (widget.enabled) {
      final ok = await AppLockService.verifyPin(widget.userId, _pin);
      if (!mounted) return;
      if (ok) {
        await AppLockService.disable(widget.userId);
        if (mounted) Navigator.pop(context, false);
      } else if (_pin.length == 6) {
        setState(() {
          _pin = '';
          _error = 'Неверный PIN';
        });
      }
      return;
    }

    final first = _firstPin;
    if (first == null) {
      setState(() {
        _firstPin = _pin;
        _pin = '';
      });
      return;
    }
    if (_pin == first) {
      await AppLockService.setPin(widget.userId, _pin);
      if (mounted) Navigator.pop(context, true);
    } else {
      setState(() {
        _pin = '';
        _firstPin = null;
        _error = 'PIN не совпал';
      });
    }
  }

  void _backspace() {
    if (_pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final title = widget.enabled
        ? 'Отключить PIN'
        : (_firstPin == null ? 'Создайте PIN' : 'Повторите PIN');
    final subtitle = widget.enabled
        ? 'Введите текущий PIN'
        : (_firstPin == null
              ? 'Минимум 4 цифры'
              : 'Введите тот же код ещё раз');
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              _error ?? subtitle,
              style: TextStyle(
                color: _error != null
                    ? Colors.redAccent
                    : (isDark ? Colors.white60 : Colors.black54),
              ),
            ),
            const SizedBox(height: 22),
            _PinDots(length: _pin.length, error: _error != null),
            const SizedBox(height: 24),
            _Keypad(onDigit: _pushDigit, onBackspace: _backspace),
          ],
        ),
      ),
    );
  }
}

class _PinDots extends StatelessWidget {
  final int length;
  final bool error;

  const _PinDots({required this.length, required this.error});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(6, (i) {
        final active = i < length;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: active ? 14 : 11,
          height: active ? 14 : 11,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: active
                ? (error ? Colors.redAccent : const Color(0xFF1E88E5))
                : Colors.transparent,
            shape: BoxShape.circle,
            border: Border.all(
              color: error
                  ? Colors.redAccent
                  : const Color(0xFF1E88E5).withValues(alpha: 0.65),
              width: 1.4,
            ),
          ),
        );
      }),
    );
  }
}

class _Keypad extends StatelessWidget {
  final Future<void> Function(String digit) onDigit;
  final VoidCallback onBackspace;

  const _Keypad({required this.onDigit, required this.onBackspace});

  @override
  Widget build(BuildContext context) {
    final keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', 'back'];
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.35,
      ),
      itemCount: keys.length,
      itemBuilder: (context, index) {
        final key = keys[index];
        if (key.isEmpty) return const SizedBox.shrink();
        final isBack = key == 'back';
        return Material(
          color: Theme.of(context).brightness == Brightness.dark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.white,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: isBack ? onBackspace : () => onDigit(key),
            child: Center(
              child: isBack
                  ? const Icon(Icons.backspace_outlined)
                  : Text(
                      key,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }
}
