import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../services/auth_service.dart';
import '../utils/locale_utils.dart';
import '../widgets/auth_theme_toggle.dart';
import '../widgets/privacy_consent_dialog.dart';
import 'auth_screen.dart';
import 'main_screen.dart';
import 'profile_setup_screen.dart';

class CodeVerificationScreen extends StatefulWidget {
  final String email;
  final bool isLogin;
  const CodeVerificationScreen({
    super.key,
    required this.email,
    required this.isLogin,
  });

  @override
  State<CodeVerificationScreen> createState() => _CodeVerificationScreenState();
}

class _CodeVerificationScreenState extends State<CodeVerificationScreen> {
  final _codeController = TextEditingController();
  bool _isLoading = false;
  String _inlineError = ''; // ошибка прямо под полем — её невозможно пропустить

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _verifyCode() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() {
        _inlineError = tr(
          context,
          'Введите код из письма',
          'Enter the email code',
        );
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _inlineError = '';
    });

    try {
      final auth = context.read<AuthService>();
      final result = await auth.verifyCode(widget.email, code);
      final isNew = result['is_new'] as bool;
      debugPrint(
        '🔐 verifyCode → is_new=$isNew, currentUser=${auth.currentUser?.id}',
      );

      if (!mounted) return;

      // ── Унифицированная логика ────────────────────────────────
      // Если у email нет профиля (is_new == true) — независимо от того,
      // нажал юзер «Войти» или «Регистрация», ведём его в setup профиля.
      // Это исключает «глухой тупик», когда login возвращает 'Пользователь
      // не найден', а юзер не понимает что делать.
      if (isNew) {
        final tempToken = result['temp_token'] as String;

        // Перед созданием профиля — обязательное согласие с политикой
        // конфиденциальности (один раз на устройство).
        final accepted = await showPrivacyConsentDialog(context);
        if (!mounted) return;
        if (!accepted) {
          setState(() {
            _inlineError = tr(
              context,
              'Чтобы продолжить регистрацию, нужно принять политику конфиденциальности.',
              'To continue registration, you need to accept the privacy policy.',
            );
          });
          return;
        }

        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => ProfileSetupScreen(tempToken: tempToken),
          ),
        );
        return;
      }

      // Существующий пользователь — verifyCode должен был подгрузить профиль.
      if (auth.currentUser == null) {
        throw Exception(
          tr(
            context,
            'Не удалось загрузить профиль. Проверьте подключение и попробуйте ещё раз.',
            'Could not load your profile. Check your connection and try again.',
          ),
        );
      }
      // Явно ставим MainScreen единственным маршрутом — никакие колебания
      // currentUser в фоне не «выкинут» юзера обратно на email-экран.
      context.read<ThemeProvider>().showChatsTab();
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const MainScreen()),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '').trim();
      debugPrint('❌ verifyCode error: $msg');
      setState(() {
        _inlineError = msg.isEmpty
            ? tr(
                context,
                'Не удалось войти. Попробуйте ещё раз.',
                'Could not sign in. Try again.',
              )
            : msg;
      });
      // Дополнительно показываем диалог — чтобы пользователь точно увидел.
      await _showErrorDialog(_inlineError);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _showErrorDialog(String message) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, 'Не получилось', 'Something went wrong')),
        content: SelectableText(message),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: message));
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(
                  content: Text(
                    tr(ctx, 'Текст ошибки скопирован', 'Error text copied'),
                  ),
                ),
              );
            },
            child: Text(tr(ctx, 'Скопировать', 'Copy')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr(ctx, 'Ок', 'OK')),
          ),
        ],
      ),
    );
  }

  Future<void> _goBackToEmail() async {
    await context.read<AuthService>().clearPendingAuthChallenge();
    if (!mounted) return;
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      nav.pushReplacement(
        MaterialPageRoute(builder: (_) => const AuthScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          final compact = width < 720;
          final panelWidth = compact ? width.clamp(320.0, 460.0) : 440.0;
          final horizontal = compact ? 18.0 : 32.0;
          final panel = isDark ? const Color(0xFF101820) : Colors.white;
          final input = isDark
              ? const Color(0xFF172331)
              : const Color(0xFFF3F6F9);
          final border = isDark
              ? Colors.white.withAlpha(20)
              : Colors.black.withAlpha(14);

          return Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: isDark
                          ? const [
                              Color(0xFF081018),
                              Color(0xFF101820),
                              Color(0xFF0B1118),
                            ]
                          : const [
                              Color(0xFFEAF1F8),
                              Color(0xFFF8FAFC),
                              Color(0xFFEFF6F8),
                            ],
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontal,
                      vertical: compact ? 22 : 34,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: panelWidth,
                        minHeight: compact ? 0 : height * 0.72,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _VerificationLogoBlock(isDark: isDark),
                          const SizedBox(height: 26),
                          Material(
                            color: panel,
                            elevation: 12,
                            shadowColor: Colors.black.withAlpha(
                              isDark ? 100 : 24,
                            ),
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              padding: const EdgeInsets.all(22),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    tr(
                                      context,
                                      'Введите код',
                                      'Enter the code',
                                    ),
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${tr(context, 'Код отправлен на', 'Code sent to')} ${widget.email}',
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white60
                                          : Colors.black54,
                                      height: 1.35,
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  TextField(
                                    controller: _codeController,
                                    enabled: !_isLoading,
                                    decoration: InputDecoration(
                                      labelText: tr(
                                        context,
                                        'Код из письма',
                                        'Email code',
                                      ),
                                      errorText: _inlineError.isEmpty
                                          ? null
                                          : _inlineError,
                                      counterText: '',
                                      prefixIcon: const Icon(
                                        Icons.password_rounded,
                                      ),
                                      filled: true,
                                      fillColor: input,
                                      border: _verificationInputBorder(border),
                                      enabledBorder: _verificationInputBorder(
                                        border,
                                      ),
                                      focusedBorder: _verificationInputBorder(
                                        const Color(0xFF2AABEE),
                                      ),
                                    ),
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black87,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0,
                                    ),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          signed: false,
                                          decimal: false,
                                        ),
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    maxLength: 8,
                                    autofocus: true,
                                    onChanged: (_) {
                                      if (_inlineError.isNotEmpty) {
                                        setState(() => _inlineError = '');
                                      }
                                    },
                                    onSubmitted: (_) => _verifyCode(),
                                  ),
                                  const SizedBox(height: 14),
                                  SizedBox(
                                    height: 52,
                                    child: FilledButton(
                                      onPressed: _isLoading
                                          ? null
                                          : _verifyCode,
                                      style: FilledButton.styleFrom(
                                        backgroundColor: const Color(
                                          0xFF1E88E5,
                                        ),
                                        foregroundColor: Colors.white,
                                        disabledBackgroundColor: const Color(
                                          0xFF1E88E5,
                                        ).withValues(alpha: 0.45),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                      ),
                                      child: _isLoading
                                          ? const SizedBox(
                                              width: 22,
                                              height: 22,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.5,
                                                color: Colors.white,
                                              ),
                                            )
                                          : Text(
                                              widget.isLogin
                                                  ? tr(
                                                      context,
                                                      'Войти',
                                                      'Sign in',
                                                    )
                                                  : tr(
                                                      context,
                                                      'Продолжить',
                                                      'Continue',
                                                    ),
                                            ),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  TextButton(
                                    onPressed: _isLoading
                                        ? null
                                        : _goBackToEmail,
                                    child: Text(
                                      tr(
                                        context,
                                        'Изменить email',
                                        'Change email',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: MediaQuery.paddingOf(context).top + 10,
                left: 14,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.10)
                            : Colors.white.withValues(alpha: 0.66),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.20)
                              : const Color(0xFFB9D9F5),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark ? 0.22 : 0.07,
                            ),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _goBackToEmail,
                          borderRadius: BorderRadius.circular(20),
                          child: SizedBox(
                            width: 52,
                            height: 52,
                            child: Icon(
                              Icons.arrow_back_rounded,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF111827),
                              size: 28,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: MediaQuery.paddingOf(context).top + 10,
                right: 14,
                child: AuthThemeToggle(
                  isDark: isDark,
                  tooltip: tr(context, 'Тема', 'Theme'),
                  onPressed: themeProvider.toggleTheme,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _VerificationLogoBlock extends StatelessWidget {
  const _VerificationLogoBlock({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF2AABEE), Color(0xFF4F8CFF)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF2AABEE).withAlpha(70),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: const Icon(
            Icons.mark_email_read_rounded,
            color: Colors.white,
            size: 42,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Nexus Chat',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 34,
            height: 1.05,
            fontWeight: FontWeight.w900,
            color: isDark ? Colors.white : const Color(0xFF111827),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          tr(context, 'Подтверждение email', 'Email verification'),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: isDark ? Colors.white60 : Colors.black54,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

OutlineInputBorder _verificationInputBorder(Color color) {
  return OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: color),
  );
}
