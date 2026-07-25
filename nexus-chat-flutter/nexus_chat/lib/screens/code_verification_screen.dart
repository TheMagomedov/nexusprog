import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../services/auth_service.dart';
import '../widgets/privacy_consent_dialog.dart';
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
      setState(() => _inlineError = 'Введите код из письма');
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
            _inlineError =
                'Чтобы продолжить регистрацию, нужно принять политику конфиденциальности.';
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
          'Не удалось загрузить профиль. Проверьте подключение и попробуйте ещё раз.',
        );
      }
      // Явно ставим MainScreen единственным маршрутом — никакие колебания
      // currentUser в фоне не «выкинут» юзера обратно на email-экран.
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
            ? 'Не удалось войти. Попробуйте ещё раз.'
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
        title: const Text('Не получилось'),
        content: SelectableText(message),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: message));
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('Текст ошибки скопирован')),
              );
            },
            child: const Text('Скопировать'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Ок'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();
    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF0C0C14)
          : const Color(0xFFE8F0FF),
      appBar: AppBar(
        title: Text(widget.isLogin ? 'Вход' : 'Подтверждение'),
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : const Color(0xFF1A1A2E),
        elevation: 0,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              tooltip: isDark ? 'Светлая тема' : 'Тёмная тема',
              iconSize: 19,
              color: isDark ? Colors.amber.shade200 : Colors.black54,
              onPressed: themeProvider.toggleTheme,
              icon: Icon(
                isDark ? Icons.wb_sunny_rounded : Icons.dark_mode_rounded,
              ),
            ),
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? const [
                    Color(0xFF0C0C14),
                    Color(0xFF1A1A28),
                    Color(0xFF0C0C14),
                  ]
                : const [
                    Color(0xFFE8F0FF),
                    Color(0xFFF5EEFF),
                    Color(0xFFE8F6FF),
                  ],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withAlpha(12)
                      : Colors.white.withAlpha(220),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withAlpha(22)
                        : Colors.white.withAlpha(200),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: isDark ? Colors.black26 : Colors.black12,
                      blurRadius: 26,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.mark_email_read_outlined,
                      size: 42,
                      color: isDark ? Colors.white : const Color(0xFF1565C0),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Код отправлен на ${widget.email}',
                      style: TextStyle(
                        color: isDark ? Colors.white70 : Colors.black54,
                        fontSize: 15,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 22),
                    TextField(
                      controller: _codeController,
                      decoration: InputDecoration(
                        labelText: 'Код из письма',
                        errorText: _inlineError.isEmpty ? null : _inlineError,
                        counterText: '',
                      ),
                      style: TextStyle(
                        color: isDark ? Colors.white : Colors.black87,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: false,
                        decimal: false,
                      ),
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: 8,
                      autofocus: true,
                      onChanged: (_) {
                        if (_inlineError.isNotEmpty) {
                          setState(() => _inlineError = '');
                        }
                      },
                      onSubmitted: (_) => _verifyCode(),
                    ),
                    const SizedBox(height: 22),
                    FilledButton(
                      onPressed: _isLoading ? null : _verifyCode,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(double.infinity, 52),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _isLoading
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: Colors.white,
                              ),
                            )
                          : Text(widget.isLogin ? 'Войти' : 'Продолжить'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
