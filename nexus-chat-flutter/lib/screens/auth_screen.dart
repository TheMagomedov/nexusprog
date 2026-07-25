import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/locale_provider.dart';
import '../providers/theme_provider.dart';
import '../services/auth_service.dart';
import '../widgets/auth_theme_toggle.dart';
import 'code_verification_screen.dart';
import 'register_screen.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _emailController = TextEditingController();
  final _emailFocus = FocusNode();
  bool _isLoading = false;
  String? _inlineError;
  String? _inlineStatus;

  @override
  void dispose() {
    _emailController.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  String _t(String ru, String en) {
    final isRu = context.read<LocaleProvider>().locale.languageCode == 'ru';
    return isRu ? ru : en;
  }

  String _cleanEmail(String input) =>
      input.trim().replaceAll(RegExp(r'[\u0000-\u001F]'), '').toLowerCase();

  Future<void> _login() async {
    if (_isLoading) return;
    final email = _cleanEmail(_emailController.text);

    if (email.isEmpty) {
      _setInlineError(_t('Введите email', 'Enter email'));
      _emailFocus.requestFocus();
      return;
    }
    if (!email.contains('@') || !email.contains('.')) {
      _setInlineError(_t('Введите корректный email', 'Enter a valid email'));
      _emailFocus.requestFocus();
      return;
    }

    setState(() {
      _isLoading = true;
      _inlineError = null;
      _inlineStatus = _t(
        'Отправляем код на почту...',
        'Sending a code to your email...',
      );
    });

    try {
      final auth = context.read<AuthService>();
      await auth.sendCode(email, isLogin: true);
      if (!mounted) return;
      setState(() {
        _inlineStatus = _t(
          'Код отправлен. Открываем ввод кода...',
          'Code sent. Opening verification...',
        );
      });
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CodeVerificationScreen(email: email, isLogin: true),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final message = _humanError(e);
      _setInlineError(message);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          if (_inlineStatus?.startsWith('Код отправлен') == true ||
              _inlineStatus?.startsWith('Code sent') == true) {
            _inlineStatus = null;
          }
        });
      }
    }
  }

  void _setInlineError(String message) {
    setState(() {
      _inlineError = message;
      _inlineStatus = null;
    });
  }

  String _humanError(Object error) {
    final raw = error.toString().replaceFirst('Exception: ', '').trim();
    final lower = raw.toLowerCase();
    if (lower.contains('not found') || lower.contains('пользователь')) {
      return _t(
        'Пользователь с таким email не найден. Зарегистрируйтесь.',
        'No user found with this email. Create an account.',
      );
    }
    if (lower.contains('timeout') || lower.contains('вовремя')) {
      return _t('Сервер не ответил вовремя', 'Server did not respond in time');
    }
    if (raw.isEmpty) {
      return _t('Ошибка входа. Попробуйте снова.', 'Sign-in error. Try again.');
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRu = context.watch<LocaleProvider>().locale.languageCode == 'ru';
    final themeProvider = context.watch<ThemeProvider>();
    final lastErr = context.watch<AuthService>().lastLoginError;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          final compact = width < 720;
          final panelWidth = compact ? width.clamp(320.0, 460.0) : 440.0;
          final horizontal = compact ? 18.0 : 32.0;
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
                          _LogoBlock(isDark: isDark, isRu: isRu),
                          const SizedBox(height: 26),
                          _LoginCard(
                            isDark: isDark,
                            isRu: isRu,
                            emailController: _emailController,
                            emailFocus: _emailFocus,
                            isLoading: _isLoading,
                            inlineError: _inlineError ?? lastErr,
                            inlineStatus: _inlineStatus,
                            onLogin: _login,
                            onRegister: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const RegisterScreen(),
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
                right: 14,
                child: AuthThemeToggle(
                  isDark: isDark,
                  tooltip: isRu ? 'Тема' : 'Theme',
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

class _LogoBlock extends StatelessWidget {
  const _LogoBlock({required this.isDark, required this.isRu});

  final bool isDark;
  final bool isRu;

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
          child: const Icon(Icons.chat_rounded, color: Colors.white, size: 42),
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
          isRu ? 'Вход по коду из почты' : 'Sign in with an email code',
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

class _LoginCard extends StatelessWidget {
  const _LoginCard({
    required this.isDark,
    required this.isRu,
    required this.emailController,
    required this.emailFocus,
    required this.isLoading,
    required this.inlineError,
    required this.inlineStatus,
    required this.onLogin,
    required this.onRegister,
  });

  final bool isDark;
  final bool isRu;
  final TextEditingController emailController;
  final FocusNode emailFocus;
  final bool isLoading;
  final String? inlineError;
  final String? inlineStatus;
  final VoidCallback onLogin;
  final VoidCallback onRegister;

  @override
  Widget build(BuildContext context) {
    final panel = isDark ? const Color(0xFF101820) : Colors.white;
    final input = isDark ? const Color(0xFF172331) : const Color(0xFFF3F6F9);
    final border = isDark
        ? Colors.white.withAlpha(20)
        : Colors.black.withAlpha(14);
    return Material(
      color: panel,
      elevation: 12,
      shadowColor: Colors.black.withAlpha(isDark ? 100 : 24),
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
              isRu ? 'Войти в аккаунт' : 'Sign in',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 6),
            Text(
              isRu
                  ? 'Введите email, и мы отправим код подтверждения.'
                  : 'Enter your email and we will send a verification code.',
              style: TextStyle(
                color: isDark ? Colors.white60 : Colors.black54,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: emailController,
              focusNode: emailFocus,
              enabled: !isLoading,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onSubmitted: (_) {
                if (!isLoading) onLogin();
              },
              decoration: InputDecoration(
                labelText: 'Email',
                prefixIcon: const Icon(Icons.email_outlined),
                filled: true,
                fillColor: input,
                border: _inputBorder(border),
                enabledBorder: _inputBorder(border),
                focusedBorder: _inputBorder(const Color(0xFF2AABEE)),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: isLoading ? null : onLogin,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: isLoading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : Text(isRu ? 'Войти' : 'Sign in'),
              ),
            ),
            if (inlineStatus != null) ...[
              const SizedBox(height: 12),
              _InlineNotice(
                text: inlineStatus!,
                icon: Icons.sync_rounded,
                color: const Color(0xFF2AABEE),
              ),
            ],
            if (inlineError != null) ...[
              const SizedBox(height: 12),
              _InlineNotice(
                text: inlineError!,
                icon: Icons.error_outline_rounded,
                color: const Color(0xFFE53935),
              ),
            ],
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: isLoading ? null : onRegister,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(isRu ? 'Создать аккаунт' : 'Create account'),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    required this.text,
    required this.icon,
    required this.color,
  });

  final String text;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withAlpha(22),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withAlpha(80)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

OutlineInputBorder _inputBorder(Color color) {
  return OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: color),
  );
}
