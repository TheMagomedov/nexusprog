import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/auth_service.dart';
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
      _showError('Введите email');
      return;
    }
    if (!email.contains('@') || !email.contains('.')) {
      _showError('Введите корректный email');
      return;
    }

    setState(() => _isLoading = true);

    try {
      final auth = context.read<AuthService>();
      await auth.sendCode(email);

      if (!mounted) return;

      _showSuccess('Код отправлен на $email');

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
      return 'Этот email уже зарегистрирован. Войдите или используйте другой.';
    }
    if (raw.contains('Нет подключения') ||
        raw.contains('SocketException') ||
        raw.contains('Failed host lookup')) {
      return 'Нет подключения к интернету. Проверьте соединение.';
    }
    if (raw.contains('соединения с сервером') ||
        raw.contains('ClientException')) {
      return 'Не удалось подключиться к серверу. Попробуйте позже.';
    }
    if (raw.contains('Пользователь с таким email не найден')) {
      return 'Пользователь с таким email не найден.';
    }
    if (raw.contains('Аккаунт заблокирован')) {
      return 'Ваш аккаунт заблокирован. Обратитесь в поддержку.';
    }
    if (raw.contains('invalid characters')) {
      return 'Некорректный email. Проверьте ввод.';
    }
    return raw.isNotEmpty ? raw : 'Произошла неизвестная ошибка.';
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Регистрация'),
        backgroundColor: isDark ? Colors.black : Colors.white,
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? [Colors.grey.shade900, Colors.black]
                : [Colors.blue.shade50, Colors.white],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextField(
                controller: _emailController,
                decoration: InputDecoration(
                  labelText: 'Email',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30),
                  ),
                  prefixIcon: const Icon(Icons.email),
                ),
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                onSubmitted: (_) => _isLoading ? null : _register(),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _isLoading ? null : _register,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30),
                  ),
                ),
                child: _isLoading
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Получить код'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
