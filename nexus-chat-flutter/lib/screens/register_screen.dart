import 'package:flutter/material.dart';
import 'dart:ui';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../services/auth_service.dart';
import '../utils/locale_utils.dart';
import '../widgets/auth_theme_toggle.dart';
import 'code_verification_screen.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _emailController = TextEditingController();
  bool _isLoading = false;

  String _cleanEmail(String input) {
    return input.trim().replaceAll(RegExp(r'[\u0000-\u001F]'), '');
  }

  // ─────────────────────────────────────────
  // Показать красивый SnackBar с ошибкой
  // ─────────────────────────────────────────
  void _showError(String message) {
    if (!mounted) return;
    // Убираем префикс "Exception: " если есть
    final clean = message.replaceAll('Exception: ', '').trim();
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(clean, style: const TextStyle(color: Colors.white)),
            ),
          ],
        ),
        backgroundColor: const Color(0xFFD32F2F),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  // ─────────────────────────────────────────
  // Показать зелёный SnackBar с успехом
  // ─────────────────────────────────────────
  void _showSuccess(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(
              Icons.check_circle_outline,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(message, style: const TextStyle(color: Colors.white)),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF388E3C),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _register() async {
    final rawEmail = _emailController.text;
    final email = _cleanEmail(rawEmail);

    // ── Валидация ──────────────────────────
    if (email.isEmpty) {
      _showError(tr(context, 'Введите email', 'Enter email'));
      return;
    }
    if (!email.contains('@') || !email.contains('.')) {
      _showError(
        tr(context, 'Введите корректный email', 'Enter a valid email'),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final auth = context.read<AuthService>();
      await auth.sendCode(email);

      if (!mounted) return;

      _showSuccess('${tr(context, 'Код отправлен на', 'Code sent to')} $email');

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) =>
              CodeVerificationScreen(email: email, isLogin: false),
        ),
      );
    } catch (e) {
      // ── Человекочитаемые сообщения ─────────
      final raw = e.toString().replaceAll('Exception: ', '');
      final message = _mapError(raw);
      _showError(message);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Маппинг технических ошибок → понятный текст
  String _mapError(String raw) {
    if (raw.contains('Email уже зарегистрирован') ||
        raw.contains('already registered')) {
      return tr(
        context,
        'Этот email уже зарегистрирован. Войдите или используйте другой.',
        'This email is already registered. Sign in or use another one.',
      );
    }
    if (raw.contains('Нет подключения') ||
        raw.contains('SocketException') ||
        raw.contains('Failed host lookup')) {
      return tr(
        context,
        'Нет подключения к интернету. Проверьте соединение.',
        'No internet connection. Check your connection.',
      );
    }
    if (raw.contains('соединения с сервером') ||
        raw.contains('ClientException')) {
      return tr(
        context,
        'Не удалось подключиться к серверу. Попробуйте позже.',
        'Could not connect to the server. Try again later.',
      );
    }
    if (raw.contains('Пользователь с таким email не найден')) {
      return tr(
        context,
        'Пользователь с таким email не найден.',
        'No user found with this email.',
      );
    }
    if (raw.contains('Аккаунт заблокирован')) {
      return tr(
        context,
        'Ваш аккаунт заблокирован. Обратитесь в поддержку.',
        'Your account is blocked. Contact support.',
      );
    }
    if (raw.contains('invalid characters')) {
      return tr(
        context,
        'Некорректный email. Проверьте ввод.',
        'Invalid email. Check what you entered.',
      );
    }
    return raw.isNotEmpty
        ? raw
        : tr(
            context,
            'Произошла неизвестная ошибка.',
            'An unknown error occurred.',
          );
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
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
                          _RegisterLogoBlock(isDark: isDark),
                          const SizedBox(height: 26),
                          _RegisterCard(
                            isDark: isDark,
                            emailController: _emailController,
                            isLoading: _isLoading,
                            onRegister: _register,
                            onBackToLogin: () => Navigator.pop(context),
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
                child: _RegisterBackButton(
                  isDark: isDark,
                  onPressed: () => Navigator.pop(context),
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

class _RegisterLogoBlock extends StatelessWidget {
  const _RegisterLogoBlock({required this.isDark});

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
          tr(
            context,
            'Создание аккаунта по email',
            'Create an account by email',
          ),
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

class _RegisterCard extends StatelessWidget {
  const _RegisterCard({
    required this.isDark,
    required this.emailController,
    required this.isLoading,
    required this.onRegister,
    required this.onBackToLogin,
  });

  final bool isDark;
  final TextEditingController emailController;
  final bool isLoading;
  final VoidCallback onRegister;
  final VoidCallback onBackToLogin;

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
              tr(context, 'Создать аккаунт', 'Create account'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 6),
            Text(
              tr(
                context,
                'Введите email, и мы отправим код подтверждения.',
                'Enter your email and we will send a verification code.',
              ),
              style: TextStyle(
                color: isDark ? Colors.white60 : Colors.black54,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: emailController,
              enabled: !isLoading,
              decoration: InputDecoration(
                labelText: 'Email',
                prefixIcon: const Icon(Icons.email_outlined),
                filled: true,
                fillColor: input,
                border: _registerInputBorder(border),
                enabledBorder: _registerInputBorder(border),
                focusedBorder: _registerInputBorder(const Color(0xFF2AABEE)),
              ),
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onSubmitted: (_) {
                if (!isLoading) onRegister();
              },
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: isLoading ? null : onRegister,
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
                    : Text(tr(context, 'Получить код', 'Get code')),
              ),
            ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: isLoading ? null : onBackToLogin,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF2AABEE),
                textStyle: const TextStyle(fontWeight: FontWeight.w800),
              ),
              child: Text(
                tr(
                  context,
                  'Уже есть аккаунт? Войти',
                  'Already have an account? Sign in',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RegisterBackButton extends StatelessWidget {
  const _RegisterBackButton({required this.isDark, required this.onPressed});

  final bool isDark;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: isDark
              ? Colors.white.withAlpha(18)
              : Colors.white.withAlpha(130),
          child: InkWell(
            onTap: onPressed,
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark
                      ? Colors.white.withAlpha(44)
                      : Colors.white.withAlpha(190),
                  width: 0.8,
                ),
              ),
              child: Icon(
                Icons.arrow_back_rounded,
                color: isDark ? Colors.white : const Color(0xFF111827),
                size: 25,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

OutlineInputBorder _registerInputBorder(Color color) {
  return OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: color),
  );
}
