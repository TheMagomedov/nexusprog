import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/qr_login_service.dart';

enum _WebAuthMode { login, register }

enum _WebAuthStep { email, code, profile }

class WebQrLoginScreen extends StatefulWidget {
  const WebQrLoginScreen({super.key});

  @override
  State<WebQrLoginScreen> createState() => _WebQrLoginScreenState();
}

class _WebQrLoginScreenState extends State<WebQrLoginScreen> {
  static const _accent = Color(0xFF1E88E5);
  static const _accentSoft = Color(0xFF2AABEE);
  static const _accentDeep = Color(0xFF1268B3);
  static const _darkCanvas = Color(0xFF080D13);
  static const _darkPanel = Color(0xFF101821);
  static const _darkBorder = Color(0xFF263443);
  static const _lightCanvas = Color(0xFFF4F7FB);
  static final _emailPattern = RegExp(
    r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
    caseSensitive: false,
  );
  static final _usernamePattern = RegExp(r'^[a-zA-Z0-9_]{4,20}$');

  final _service = QrLoginService();
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();
  final _nameController = TextEditingController();
  final _usernameController = TextEditingController();
  QrLoginChallenge? _challenge;
  Timer? _pollTimer;
  Timer? _refreshTimer;
  Timer? _countdownTimer;
  _WebAuthMode _mode = _WebAuthMode.login;
  _WebAuthStep _step = _WebAuthStep.email;
  bool _loadingQr = true;
  bool _completingQr = false;
  bool _qrExpired = false;
  bool _authBusy = false;
  String? _qrError;
  String? _authError;
  String? _codeEmail;

  @override
  void initState() {
    super.initState();
    _startChallenge();
  }

  @override
  void dispose() {
    _cancelTimers();
    _emailController.dispose();
    _codeController.dispose();
    _nameController.dispose();
    _usernameController.dispose();
    super.dispose();
  }

  void _cancelTimers() {
    _pollTimer?.cancel();
    _refreshTimer?.cancel();
    _countdownTimer?.cancel();
    _pollTimer = null;
    _refreshTimer = null;
    _countdownTimer = null;
  }

  Future<void> _startChallenge({bool keepCurrentQr = false}) async {
    _cancelTimers();
    if (mounted) {
      setState(() {
        _loadingQr = !keepCurrentQr || _challenge == null;
        _qrExpired = false;
        _qrError = null;
      });
    }
    try {
      final challenge = await _service.startWebLogin();
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _loadingQr = false;
        _qrExpired = false;
      });
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _challenge?.challengeId != challenge.challengeId) {
          return;
        }
        final expired = DateTime.now().isAfter(challenge.expiresAt);
        setState(() {
          if (expired) _qrExpired = true;
        });
        if (expired) {
          _pollTimer?.cancel();
          _pollTimer = null;
          _countdownTimer?.cancel();
          _countdownTimer = null;
        }
      });
      final refreshIn = challenge.expiresIn <= 0 ? 60 : challenge.expiresIn;
      _refreshTimer = Timer(Duration(seconds: refreshIn), () {
        _pollTimer?.cancel();
        _pollTimer = null;
        _countdownTimer?.cancel();
        _countdownTimer = null;
        if (mounted) setState(() => _qrExpired = true);
      });
      await _poll();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingQr = false;
        _qrError = _safeError(e);
      });
      _refreshTimer = Timer(
        const Duration(seconds: 5),
        () => _startChallenge(keepCurrentQr: true),
      );
    }
  }

  Future<void> _poll() async {
    final challenge = _challenge;
    if (challenge == null || _completingQr) return;
    try {
      final result = await _service.poll(challenge);
      if (!mounted || _challenge?.challengeId != challenge.challengeId) return;
      if (result.status == 'expired') {
        _pollTimer?.cancel();
        _pollTimer = null;
        _countdownTimer?.cancel();
        _countdownTimer = null;
        if (mounted) setState(() => _qrExpired = true);
        return;
      }
      if (!result.approved) return;

      _completingQr = true;
      _cancelTimers();
      await context.read<AuthService>().completeTokenLogin(
        accessToken: result.accessToken!,
        refreshToken: result.refreshToken!,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _qrError = _safeError(e));
    } finally {
      _completingQr = false;
    }
  }

  Uint8List? _qrBytes() {
    final raw = _challenge?.qrPng;
    if (raw == null || raw.isEmpty) return null;
    final comma = raw.indexOf(',');
    final base64Part = comma >= 0 ? raw.substring(comma + 1) : raw;
    return base64Decode(base64Part);
  }

  String _safeError(Object error) {
    var text = error.toString().replaceFirst('Exception: ', '').trim();
    if (text.isEmpty) return 'Не удалось выполнить действие';
    final lower = text.toLowerCase();
    if (lower.contains('access_token') ||
        lower.contains('refresh_token') ||
        lower.contains('temp_token') ||
        lower.contains('authorization') ||
        lower.contains('bearer ')) {
      return 'Не удалось выполнить действие. Попробуйте ещё раз.';
    }
    if (text.length > 180) text = '${text.substring(0, 180)}...';
    return text;
  }

  String get _cleanEmail => _emailController.text.trim().toLowerCase();

  void _setMode(_WebAuthMode mode) {
    if (_authBusy || _mode == mode) return;
    setState(() {
      _mode = mode;
      _step = _WebAuthStep.email;
      _authError = null;
      _codeEmail = null;
      _codeController.clear();
      _nameController.clear();
      _usernameController.clear();
    });
  }

  Future<void> _sendCode() async {
    final email = _cleanEmail;
    if (!_emailPattern.hasMatch(email)) {
      setState(() => _authError = 'Введите корректный email');
      return;
    }
    setState(() {
      _authBusy = true;
      _authError = null;
    });
    try {
      await context.read<AuthService>().sendCode(
        email,
        isLogin: _mode == _WebAuthMode.login,
      );
      if (!mounted) return;
      setState(() {
        _codeEmail = email;
        _step = _WebAuthStep.code;
        _codeController.clear();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _authError = _safeError(e));
    } finally {
      if (mounted) setState(() => _authBusy = false);
    }
  }

  Future<void> _verifyCode() async {
    final email = _codeEmail ?? _cleanEmail;
    final code = _codeController.text.trim();
    if (!_emailPattern.hasMatch(email)) {
      setState(() => _authError = 'Введите корректный email');
      return;
    }
    if (code.length < 4) {
      setState(() => _authError = 'Введите код из письма');
      return;
    }
    setState(() {
      _authBusy = true;
      _authError = null;
    });
    try {
      final result = await context.read<AuthService>().verifyCode(email, code);
      if (!mounted) return;
      final isNew = result['is_new'] == true;
      if (isNew) {
        final emailName = email.split('@').first;
        _nameController.text = emailName;
        _usernameController.text = _usernameCandidate(emailName);
        setState(() => _step = _WebAuthStep.profile);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _authError = _safeError(e));
    } finally {
      if (mounted) setState(() => _authBusy = false);
    }
  }

  String _usernameCandidate(String value) {
    final cleaned = value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_]'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final fallback = cleaned.isEmpty ? 'nexus_user' : cleaned;
    return fallback.length >= 4
        ? fallback.substring(0, fallback.length.clamp(4, 20))
        : '${fallback}1234'.substring(0, 4);
  }

  Future<void> _finishProfile() async {
    final displayName = _nameController.text.trim();
    final username = _usernameController.text.trim().toLowerCase();
    if (displayName.isEmpty || displayName.length > 100) {
      setState(() => _authError = 'Введите имя от 1 до 100 символов');
      return;
    }
    if (!_usernamePattern.hasMatch(username)) {
      setState(
        () => _authError =
            'Username: 4-20 символов, латиница, цифры или подчёркивание',
      );
      return;
    }
    setState(() {
      _authBusy = true;
      _authError = null;
    });
    try {
      await context.read<AuthService>().setProfile(username, displayName);
    } catch (e) {
      if (!mounted) return;
      setState(() => _authError = _safeError(e));
    } finally {
      if (mounted) setState(() => _authBusy = false);
    }
  }

  void _backToEmail() {
    if (_authBusy) return;
    setState(() {
      _step = _WebAuthStep.email;
      _authError = null;
      _codeEmail = null;
      _codeController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final qrBytes = _qrBytes();
    final qrExpired =
        _qrExpired ||
        (_challenge != null && DateTime.now().isAfter(_challenge!.expiresAt));
    final qrSecondsLeft = _challenge == null || qrExpired
        ? 0
        : _challenge!.expiresAt
              .difference(DateTime.now())
              .inSeconds
              .clamp(0, 60)
              .toInt();
    final background = isDark
        ? const [_darkCanvas, Color(0xFF0C1420), Color(0xFF080D13)]
        : const [_lightCanvas, Color(0xFFEFF5FA), Colors.white];
    final baseTheme = Theme.of(context);
    final authTheme = baseTheme.copyWith(
      colorScheme: baseTheme.colorScheme.copyWith(
        primary: _accentDeep,
        secondary: _accent,
        tertiary: _accentSoft,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: _accentDeep,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: _accentDeep,
        selectionColor: _accent.withValues(alpha: 0.22),
        selectionHandleColor: _accentDeep,
      ),
    );

    return Theme(
      data: authTheme,
      child: Scaffold(
        backgroundColor: isDark ? _darkCanvas : _lightCanvas,
        body: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: background,
            ),
          ),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1380),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 1020;
                      final authPanel = _AuthPanel(
                        isDark: isDark,
                        mode: _mode,
                        step: _step,
                        busy: _authBusy,
                        error: _authError,
                        emailController: _emailController,
                        codeController: _codeController,
                        nameController: _nameController,
                        usernameController: _usernameController,
                        codeEmail: _codeEmail,
                        onModeChanged: _setMode,
                        onSendCode: _sendCode,
                        onVerifyCode: _verifyCode,
                        onFinishProfile: _finishProfile,
                        onBackToEmail: _backToEmail,
                      );
                      final qrPanel = _QrPanel(
                        isDark: isDark,
                        qrBytes: qrBytes,
                        loading: _loadingQr,
                        completing: _completingQr,
                        expired: qrExpired,
                        secondsLeft: qrSecondsLeft,
                        error: _qrError,
                        onRefresh: () => _startChallenge(),
                      );

                      return DecoratedBox(
                        decoration: BoxDecoration(
                          color: isDark
                              ? _darkPanel.withValues(alpha: 0.94)
                              : Colors.white.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: isDark
                                ? _darkBorder.withValues(alpha: 0.76)
                                : const Color(0xFFE1E8F0),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.34 : 0.10,
                              ),
                              blurRadius: 34,
                              offset: const Offset(0, 22),
                            ),
                          ],
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: wide ? 38 : 22,
                            vertical: wide ? 34 : 22,
                          ),
                          child: wide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      flex: 4,
                                      child: _BrandPanel(isDark: isDark),
                                    ),
                                    const SizedBox(width: 32),
                                    Expanded(
                                      flex: 5,
                                      child: Center(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 540,
                                          ),
                                          child: authPanel,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 32),
                                    Expanded(
                                      flex: 4,
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 430,
                                          ),
                                          child: qrPanel,
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _BrandPanel(isDark: isDark),
                                    const SizedBox(height: 24),
                                    authPanel,
                                    const SizedBox(height: 22),
                                    qrPanel,
                                  ],
                                ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BrandPanel extends StatelessWidget {
  const _BrandPanel({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final muted = isDark ? Colors.white60 : Colors.black54;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 66,
          height: 66,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [
                _WebQrLoginScreenState._accentSoft,
                _WebQrLoginScreenState._accent,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: _WebQrLoginScreenState._accent.withValues(alpha: 0.28),
                blurRadius: 24,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: const Icon(Icons.chat_rounded, color: Colors.white, size: 34),
        ),
        const SizedBox(height: 22),
        const Text(
          'Nexus Chat Web',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 12),
        Text(
          'Войдите по email-коду, зарегистрируйте новый аккаунт или подключите web через QR-код с телефона.',
          style: TextStyle(color: muted, fontSize: 16, height: 1.45),
        ),
        const SizedBox(height: 28),
        _SecurityRow(
          icon: Icons.mark_email_read_rounded,
          text: 'Одноразовый код действует ограниченное время',
          isDark: isDark,
        ),
        const SizedBox(height: 14),
        _SecurityRow(
          icon: Icons.lock_clock_rounded,
          text:
              'Сессия создаётся отдельно для web и видна в активных устройствах',
          isDark: isDark,
        ),
        const SizedBox(height: 14),
        _SecurityRow(
          icon: Icons.https_rounded,
          text: 'Токены не показываются в интерфейсе и не пишутся в debug-логи',
          isDark: isDark,
        ),
      ],
    );
  }
}

class _SecurityRow extends StatelessWidget {
  const _SecurityRow({
    required this.icon,
    required this.text,
    required this.isDark,
  });

  final IconData icon;
  final String text;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: _WebQrLoginScreenState._accent, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.80)
                  : Colors.black87,
              fontSize: 14,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}

class _AuthPanel extends StatelessWidget {
  const _AuthPanel({
    required this.isDark,
    required this.mode,
    required this.step,
    required this.busy,
    required this.error,
    required this.emailController,
    required this.codeController,
    required this.nameController,
    required this.usernameController,
    required this.codeEmail,
    required this.onModeChanged,
    required this.onSendCode,
    required this.onVerifyCode,
    required this.onFinishProfile,
    required this.onBackToEmail,
  });

  final bool isDark;
  final _WebAuthMode mode;
  final _WebAuthStep step;
  final bool busy;
  final String? error;
  final TextEditingController emailController;
  final TextEditingController codeController;
  final TextEditingController nameController;
  final TextEditingController usernameController;
  final String? codeEmail;
  final ValueChanged<_WebAuthMode> onModeChanged;
  final VoidCallback onSendCode;
  final VoidCallback onVerifyCode;
  final VoidCallback onFinishProfile;
  final VoidCallback onBackToEmail;

  @override
  Widget build(BuildContext context) {
    final title = switch (step) {
      _WebAuthStep.email =>
        mode == _WebAuthMode.login ? 'Вход в аккаунт' : 'Регистрация',
      _WebAuthStep.code => 'Введите код',
      _WebAuthStep.profile => 'Завершите профиль',
    };
    final subtitle = switch (step) {
      _WebAuthStep.email =>
        mode == _WebAuthMode.login
            ? 'Код придёт на email вашего аккаунта.'
            : 'Укажите email, чтобы создать аккаунт Nexus Chat.',
      _WebAuthStep.code => 'Мы отправили код на ${codeEmail ?? 'email'}.',
      _WebAuthStep.profile => 'Осталось выбрать имя и username.',
    };

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 510),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF121E2A) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark
                ? _WebQrLoginScreenState._darkBorder.withValues(alpha: 0.82)
                : const Color(0xFFD9E3ED),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.26 : 0.08),
              blurRadius: 24,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: AutofillGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ModeSwitch(
                  mode: mode,
                  enabled: !busy && step == _WebAuthStep.email,
                  onChanged: onModeChanged,
                ),
                const SizedBox(height: 28),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: isDark ? Colors.white60 : Colors.black54,
                    height: 1.4,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 26),
                if (step == _WebAuthStep.email)
                  _EmailStep(
                    controller: emailController,
                    busy: busy,
                    isDark: isDark,
                    onSubmit: onSendCode,
                  )
                else if (step == _WebAuthStep.code)
                  _CodeStep(
                    controller: codeController,
                    busy: busy,
                    isDark: isDark,
                    onSubmit: onVerifyCode,
                    onBack: onBackToEmail,
                  )
                else
                  _ProfileStep(
                    nameController: nameController,
                    usernameController: usernameController,
                    busy: busy,
                    isDark: isDark,
                    onSubmit: onFinishProfile,
                  ),
                if (error != null) ...[
                  const SizedBox(height: 14),
                  _InlineError(text: error!),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({
    required this.mode,
    required this.enabled,
    required this.onChanged,
  });

  final _WebAuthMode mode;
  final bool enabled;
  final ValueChanged<_WebAuthMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 320;
        return SegmentedButton<_WebAuthMode>(
          showSelectedIcon: false,
          selected: {mode},
          style: SegmentedButton.styleFrom(
            backgroundColor: isDark
                ? const Color(0xFF172230)
                : const Color(0xFFF0F4F8),
            foregroundColor: isDark ? Colors.white70 : const Color(0xFF314052),
            selectedBackgroundColor: _WebQrLoginScreenState._accent.withValues(
              alpha: 0.18,
            ),
            selectedForegroundColor: isDark
                ? Colors.white
                : _WebQrLoginScreenState._accentDeep,
            side: BorderSide(
              color: isDark
                  ? _WebQrLoginScreenState._darkBorder
                  : const Color(0xFFD9E3ED),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onSelectionChanged: enabled
              ? (value) {
                  if (value.isNotEmpty) onChanged(value.first);
                }
              : null,
          segments: [
            ButtonSegment(
              value: _WebAuthMode.login,
              icon: const Icon(Icons.login_rounded),
              label: Text(compact ? 'Вход' : 'Войти'),
            ),
            ButtonSegment(
              value: _WebAuthMode.register,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: Text(compact ? 'Рег.' : 'Создать'),
            ),
          ],
        );
      },
    );
  }
}

class _EmailStep extends StatelessWidget {
  const _EmailStep({
    required this.controller,
    required this.busy,
    required this.isDark,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final bool busy;
  final bool isDark;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AuthTextField(
          controller: controller,
          enabled: !busy,
          isDark: isDark,
          label: 'Email',
          icon: Icons.alternate_email_rounded,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          inputFormatters: [
            FilteringTextInputFormatter.deny(RegExp(r'\s')),
            LengthLimitingTextInputFormatter(254),
          ],
          onSubmitted: (_) => onSubmit(),
        ),
        const SizedBox(height: 14),
        _SubmitButton(
          busy: busy,
          icon: Icons.mark_email_read_rounded,
          label: 'Получить код',
          onPressed: onSubmit,
        ),
      ],
    );
  }
}

class _CodeStep extends StatelessWidget {
  const _CodeStep({
    required this.controller,
    required this.busy,
    required this.isDark,
    required this.onSubmit,
    required this.onBack,
  });

  final TextEditingController controller;
  final bool busy;
  final bool isDark;
  final VoidCallback onSubmit;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AuthTextField(
          controller: controller,
          enabled: !busy,
          isDark: isDark,
          label: 'Код из письма',
          icon: Icons.pin_rounded,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(8),
          ],
          onSubmitted: (_) => onSubmit(),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            IconButton.outlined(
              tooltip: 'Назад',
              onPressed: busy ? null : onBack,
              style: IconButton.styleFrom(
                foregroundColor: _WebQrLoginScreenState._accentDeep,
                side: BorderSide(
                  color: isDark
                      ? _WebQrLoginScreenState._darkBorder
                      : const Color(0xFFD9E3ED),
                ),
              ),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SubmitButton(
                busy: busy,
                icon: Icons.verified_rounded,
                label: 'Подтвердить',
                onPressed: onSubmit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ProfileStep extends StatelessWidget {
  const _ProfileStep({
    required this.nameController,
    required this.usernameController,
    required this.busy,
    required this.isDark,
    required this.onSubmit,
  });

  final TextEditingController nameController;
  final TextEditingController usernameController;
  final bool busy;
  final bool isDark;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AuthTextField(
          controller: nameController,
          enabled: !busy,
          isDark: isDark,
          label: 'Имя',
          icon: Icons.badge_rounded,
          textCapitalization: TextCapitalization.words,
          autofillHints: const [AutofillHints.name],
          inputFormatters: [LengthLimitingTextInputFormatter(100)],
          onSubmitted: (_) => onSubmit(),
        ),
        const SizedBox(height: 12),
        _AuthTextField(
          controller: usernameController,
          enabled: !busy,
          isDark: isDark,
          label: 'Username',
          icon: Icons.alternate_email_rounded,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9_]')),
            LengthLimitingTextInputFormatter(20),
          ],
          onSubmitted: (_) => onSubmit(),
        ),
        const SizedBox(height: 14),
        _SubmitButton(
          busy: busy,
          icon: Icons.check_rounded,
          label: 'Создать аккаунт',
          onPressed: onSubmit,
        ),
      ],
    );
  }
}

class _AuthTextField extends StatelessWidget {
  const _AuthTextField({
    required this.controller,
    required this.enabled,
    required this.isDark,
    required this.label,
    required this.icon,
    this.keyboardType,
    this.autofillHints,
    this.inputFormatters,
    this.textCapitalization = TextCapitalization.none,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool enabled;
  final bool isDark;
  final String label;
  final IconData icon;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: keyboardType,
      autofillHints: autofillHints,
      inputFormatters: inputFormatters,
      textCapitalization: textCapitalization,
      textInputAction: TextInputAction.done,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        filled: true,
        fillColor: isDark ? const Color(0xFF172230) : const Color(0xFFF0F4F8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: isDark
                ? _WebQrLoginScreenState._darkBorder
                : const Color(0xFFE1E8F0),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: isDark
                ? _WebQrLoginScreenState._darkBorder
                : const Color(0xFFE1E8F0),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(
            color: _WebQrLoginScreenState._accent,
            width: 1.4,
          ),
        ),
      ),
    );
  }
}

class _SubmitButton extends StatelessWidget {
  const _SubmitButton({
    required this.busy,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final bool busy;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: busy ? null : onPressed,
      icon: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: FilledButton.styleFrom(
        backgroundColor: _WebQrLoginScreenState._accentDeep,
        disabledBackgroundColor: _WebQrLoginScreenState._accentDeep.withValues(
          alpha: 0.42,
        ),
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white70,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.26)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: Colors.redAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QrPanel extends StatelessWidget {
  const _QrPanel({
    required this.isDark,
    required this.qrBytes,
    required this.loading,
    required this.completing,
    required this.expired,
    required this.secondsLeft,
    required this.error,
    required this.onRefresh,
  });

  final bool isDark;
  final Uint8List? qrBytes;
  final bool loading;
  final bool completing;
  final bool expired;
  final int secondsLeft;
  final String? error;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final statusColor = isDark ? Colors.white60 : Colors.black54;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF121E2A).withValues(alpha: 0.92)
            : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark
              ? _WebQrLoginScreenState._darkBorder.withValues(alpha: 0.82)
              : const Color(0xFFD9E3ED),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'QR-вход',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: isDark ? Colors.white : const Color(0xFF17202B),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Код действует 1 минуту и используется один раз.',
              textAlign: TextAlign.center,
              style: TextStyle(color: statusColor, height: 1.35),
            ),
            const SizedBox(height: 12),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: expired
                      ? Colors.redAccent.withValues(alpha: 0.12)
                      : _WebQrLoginScreenState._accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: expired
                        ? Colors.redAccent.withValues(alpha: 0.28)
                        : _WebQrLoginScreenState._accent.withValues(
                            alpha: 0.24,
                          ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      expired ? Icons.lock_clock_rounded : Icons.timer_outlined,
                      size: 17,
                      color: expired
                          ? Colors.redAccent
                          : _WebQrLoginScreenState._accent,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      expired
                          ? 'Истёк'
                          : '00:${secondsLeft.toString().padLeft(2, '0')}',
                      style: TextStyle(
                        color: expired
                            ? Colors.redAccent
                            : _WebQrLoginScreenState._accentDeep,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                minHeight: 4,
                value: loading ? null : (expired ? 0 : secondsLeft / 60),
                backgroundColor: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : const Color(0xFFE7EEF6),
                color: _WebQrLoginScreenState._accent,
              ),
            ),
            const SizedBox(height: 16),
            AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE1E8F0)),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(17),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Center(
                        child: loading || qrBytes == null
                            ? const CircularProgressIndicator()
                            : Padding(
                                padding: const EdgeInsets.all(16),
                                child: ImageFiltered(
                                  imageFilter: expired
                                      ? ImageFilter.blur(sigmaX: 5, sigmaY: 5)
                                      : ImageFilter.blur(),
                                  child: Image.memory(
                                    qrBytes!,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                      ),
                      if (expired)
                        ColoredBox(
                          color: Colors.white.withValues(alpha: 0.74),
                          child: Center(
                            child: IconButton.filled(
                              tooltip: 'Обновить QR',
                              iconSize: 30,
                              onPressed: loading ? null : onRefresh,
                              style: IconButton.styleFrom(
                                backgroundColor:
                                    _WebQrLoginScreenState._accentDeep,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(58, 58),
                              ),
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              completing
                  ? 'Выполняется вход...'
                  : expired
                  ? 'QR-код истёк'
                  : 'Сканируйте из мобильного приложения',
              textAlign: TextAlign.center,
              style: TextStyle(color: statusColor, fontWeight: FontWeight.w700),
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              Text(
                error!,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
