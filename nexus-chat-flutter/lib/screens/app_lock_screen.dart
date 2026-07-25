import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/app_lock_service.dart';
import '../utils/locale_utils.dart';

class AppLockGate extends StatefulWidget {
  final String userId;
  final Widget child;
  final ValueChanged<bool>? onUnlocked;

  const AppLockGate({
    super.key,
    required this.userId,
    required this.child,
    this.onUnlocked,
  });

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  bool _enabled = false;
  bool _locked = false;
  bool _loading = true;
  bool _wasBackgrounded = false;
  bool _reportedInitialUnlock = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLockService.changes.addListener(_onLockSettingsChanged);
    AppLockService.callUiVisible.addListener(_onCallUiVisibilityChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant AppLockGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _reportedInitialUnlock = false;
      _wasBackgrounded = false;
      _load(forceLock: true);
    }
  }

  @override
  void dispose() {
    AppLockService.changes.removeListener(_onLockSettingsChanged);
    AppLockService.callUiVisible.removeListener(_onCallUiVisibilityChanged);
    WidgetsBinding.instance.removeObserver(this);
    AppLockService.setLockVisible(false);
    unawaited(AppLockService.setSecureScreen(false));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (kIsWeb) return;
    final shouldLock =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached ||
        (!kIsWeb && state == AppLifecycleState.inactive);
    if (shouldLock) {
      _wasBackgrounded = true;
      if (_enabled) unawaited(AppLockService.setSecureScreen(true));
      unawaited(_lockIfEnabled());
      return;
    }
    if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
    }
  }

  void _onLockSettingsChanged() {
    _load();
  }

  void _onCallUiVisibilityChanged() {
    if (!mounted) return;
    setState(() {});
    _syncVisibleLockState();
  }

  bool get _shouldShowLockOverlay =>
      _enabled && _locked && !AppLockService.isCallUiVisible;

  void _syncVisibleLockState() {
    AppLockService.setLockVisible(_shouldShowLockOverlay);
  }

  Future<void> _load({bool forceLock = false}) async {
    if (kIsWeb) {
      if (!mounted) return;
      setState(() {
        _enabled = false;
        _locked = false;
        _loading = false;
      });
      AppLockService.setLockVisible(false);
      return;
    }
    final enabled = await AppLockService.isEnabled(widget.userId);
    if (!mounted) return;
    var nextLocked = _locked;
    if (!enabled) {
      nextLocked = false;
    } else if (_loading || forceLock) {
      nextLocked = true;
    }
    setState(() {
      _enabled = enabled;
      _locked = nextLocked;
      _loading = false;
    });
    _syncVisibleLockState();
    unawaited(AppLockService.setSecureScreen(enabled && nextLocked));
    if (!nextLocked) {
      _reportUnlocked(fromPrompt: false);
    }
  }

  Future<void> _lockIfEnabled() async {
    if (_enabled && mounted) {
      unawaited(AppLockService.setSecureScreen(true));
      setState(() {
        _locked = true;
        _loading = false;
      });
      _syncVisibleLockState();
    }
    final enabled = await AppLockService.isEnabled(widget.userId);
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _locked = enabled;
      _loading = false;
    });
    _syncVisibleLockState();
    unawaited(AppLockService.setSecureScreen(enabled));
  }

  void _handleUnlocked() {
    setState(() => _locked = false);
    _syncVisibleLockState();
    unawaited(AppLockService.setSecureScreen(false));
    _reportUnlocked(fromPrompt: true);
  }

  void _reportUnlocked({required bool fromPrompt}) {
    final initialUnlock = fromPrompt && !_reportedInitialUnlock;
    if (_reportedInitialUnlock && !fromPrompt) return;
    _reportedInitialUnlock = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onUnlocked?.call(initialUnlock);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return widget.child;
    if (AppLockService.isCallUiVisible) return widget.child;
    if (_loading) {
      return Stack(
        children: [
          widget.child,
          Positioned.fill(
            child: Scaffold(
              backgroundColor: Theme.of(context).scaffoldBackgroundColor,
              body: const SizedBox.expand(),
            ),
          ),
        ],
      );
    }
    if (!_enabled || !_locked) return widget.child;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: AppLockPrompt(
            userId: widget.userId,
            title: tr(context, 'Nexus заблокирован', 'Nexus is locked'),
            subtitle: tr(context, 'Введите PIN-код', 'Enter PIN code'),
            onUnlocked: _handleUnlocked,
          ),
        ),
      ],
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
  int _pinLength = 4;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadPinLength();
  }

  @override
  void didUpdateWidget(covariant AppLockPrompt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) _loadPinLength();
  }

  Future<void> _loadPinLength() async {
    final length = await AppLockService.pinLength(widget.userId);
    if (!mounted) return;
    setState(() {
      _pinLength = length;
      _pin = '';
      _error = false;
      _loading = false;
    });
  }

  Future<void> _pushDigit(String digit) async {
    if (_loading || _pin.length >= _pinLength) return;
    setState(() {
      _pin += digit;
      _error = false;
    });
    if (_pin.length < _pinLength) return;

    final ok = await AppLockService.verifyPin(widget.userId, _pin);
    if (!mounted) return;
    if (ok) {
      widget.onUnlocked();
    } else {
      setState(() {
        _pin = '';
        _error = true;
      });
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
    if (_loading) {
      return Scaffold(
        backgroundColor: bg,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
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
                    _error
                        ? tr(context, 'Неверный PIN', 'Wrong PIN')
                        : widget.subtitle,
                    style: TextStyle(
                      color: _error
                          ? Colors.redAccent
                          : (isDark ? Colors.white60 : Colors.black54),
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 24),
                  _PinDots(
                    length: _pin.length,
                    pinLength: _pinLength,
                    error: _error,
                  ),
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
  int _selectedPinLength = 4;
  int _savedPinLength = 4;
  bool _loading = true;

  int get _targetPinLength =>
      widget.enabled ? _savedPinLength : _selectedPinLength;

  @override
  void initState() {
    super.initState();
    _loadPinLength();
  }

  Future<void> _loadPinLength() async {
    final length = await AppLockService.pinLength(widget.userId);
    if (!mounted) return;
    setState(() {
      _savedPinLength = length;
      _selectedPinLength = length;
      _loading = false;
    });
  }

  Future<void> _pushDigit(String digit) async {
    if (_loading || _pin.length >= _targetPinLength) return;
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (_pin.length < _targetPinLength) return;
    if (widget.enabled) {
      final ok = await AppLockService.verifyPin(widget.userId, _pin);
      if (!mounted) return;
      if (ok) {
        final disabled = await AppLockService.disable(widget.userId, pin: _pin);
        if (!mounted) return;
        if (disabled) {
          Navigator.pop(context, false);
        } else {
          setState(() {
            _pin = '';
            _error = tr(
              context,
              'Не удалось отключить PIN. Проверьте подключение',
              'Could not disable PIN. Check your connection',
            );
          });
        }
      } else {
        setState(() {
          _pin = '';
          _error = tr(context, 'Неверный PIN', 'Wrong PIN');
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
      final saved = await AppLockService.setPin(widget.userId, _pin);
      if (!mounted) return;
      if (saved) {
        Navigator.pop(context, true);
      } else {
        setState(() {
          _pin = '';
          _firstPin = null;
          _error = tr(
            context,
            'Не удалось сохранить PIN. Проверьте подключение',
            'Could not save PIN. Check your connection',
          );
        });
      }
    } else {
      setState(() {
        _pin = '';
        _firstPin = null;
        _error = tr(context, 'PIN не совпал', 'PIN does not match');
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
    if (_loading) {
      return const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    final title = widget.enabled
        ? tr(context, 'Отключить PIN', 'Disable PIN')
        : (_firstPin == null
              ? tr(context, 'Создайте PIN', 'Create PIN')
              : tr(context, 'Повторите PIN', 'Repeat PIN'));
    final subtitle = widget.enabled
        ? tr(context, 'Введите текущий PIN', 'Enter current PIN')
        : (_firstPin == null
              ? tr(
                  context,
                  'Выберите длину PIN и введите код',
                  'Choose PIN length and enter the code',
                )
              : tr(
                  context,
                  'Введите тот же код ещё раз',
                  'Enter the same code again',
                ));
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
            if (!widget.enabled && _firstPin == null) ...[
              const SizedBox(height: 18),
              SegmentedButton<int>(
                style: ButtonStyle(
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return Colors.white;
                    }
                    return const Color(0xFF1E88E5);
                  }),
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return const Color(0xFF1E88E5);
                    }
                    return Colors.transparent;
                  }),
                  side: WidgetStateProperty.all(
                    const BorderSide(color: Color(0xFF1E88E5)),
                  ),
                ),
                segments: [
                  ButtonSegment(
                    value: 4,
                    label: Text(tr(context, '4 цифры', '4 digits')),
                  ),
                  ButtonSegment(
                    value: 6,
                    label: Text(tr(context, '6 цифр', '6 digits')),
                  ),
                ],
                selected: {_selectedPinLength},
                onSelectionChanged: (value) {
                  setState(() {
                    _selectedPinLength = value.first;
                    _pin = '';
                    _firstPin = null;
                    _error = null;
                  });
                },
              ),
            ],
            const SizedBox(height: 22),
            _PinDots(
              length: _pin.length,
              pinLength: _targetPinLength,
              error: _error != null,
            ),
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
  final int pinLength;
  final bool error;

  const _PinDots({
    required this.length,
    required this.pinLength,
    required this.error,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(pinLength, (i) {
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
