import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../services/auth_service.dart';
import 'main_screen.dart';

class ProfileSetupScreen extends StatefulWidget {
  final String tempToken;
  const ProfileSetupScreen({super.key, required this.tempToken});

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  final _usernameController = TextEditingController();
  final _displayNameController = TextEditingController();
  bool _isLoading = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  Future<void> _saveProfile() async {
    final username = _usernameController.text.trim();
    final displayName = _displayNameController.text.trim();

    if (username.isEmpty || displayName.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Заполните оба поля')));
      return;
    }
    if (username.length < 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ник должен быть от 4 до 20 символов')),
      );
      return;
    }
    if (username.length > 20) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ник должен быть от 4 до 20 символов')),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final auth = context.read<AuthService>();
      auth.setTempToken(widget.tempToken);
      await auth.setProfile(username, displayName);
      if (!mounted) return;
      // После успеха профиль обязан быть подгружен. Если currentUser всё ещё
      // null — это значит что-то пошло не так, не уводим в MainScreen,
      // иначе при возврате назад юзера выкинет на AuthScreen.
      if (auth.currentUser == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось загрузить профиль. Попробуйте ещё раз.'),
          ),
        );
        return;
      }
      // Явно делаем MainScreen единственным маршрутом — даже если что-то
      // в фоне обнулит currentUser, юзер останется на главном экране.
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const MainScreen()),
        (route) => false,
      );
    } catch (e) {
      String message = e.toString().replaceFirst('Exception: ', '').trim();
      if (message.contains('уже занят') || message.contains('already taken')) {
        message = 'Этот username уже занят. Пожалуйста, выберите другой.';
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Завершение регистрации'),
        backgroundColor: isDark ? Colors.black : Colors.white,
      ),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextField(
              controller: _usernameController,
              decoration: const InputDecoration(
                labelText: 'Уникальный ник (для поиска)',
                hintText: 'например: john_doe',
                helperText: 'От 4 до 20 символов: латиница, цифры, _',
                border: OutlineInputBorder(),
                prefixText: '@',
                counterText: '',
              ),
              maxLength: 20,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9_]')),
                LengthLimitingTextInputFormatter(20),
              ],
              autofocus: true,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _displayNameController,
              decoration: const InputDecoration(
                labelText: 'Отображаемое имя (видят все)',
                hintText: 'например: Джон',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 32),
            ElevatedButton(
              onPressed: _isLoading ? null : _saveProfile,
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
              child: _isLoading
                  ? const CircularProgressIndicator()
                  : const Text('Завершить регистрацию'),
            ),
          ],
        ),
      ),
    );
  }
}
