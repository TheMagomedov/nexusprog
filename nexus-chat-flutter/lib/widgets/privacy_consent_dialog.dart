import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../design_system/nexus_glass.dart';
import '../screens/privacy_policy_screen.dart';

/// Показывает обязательное окно согласия с политикой конфиденциальности
/// при каждой новой регистрации. Возвращает [true], если пользователь
/// нажал «Принимаю», иначе [false].
Future<bool> showPrivacyConsentDialog(BuildContext context) async {
  final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
  final accepted = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    transitionDuration: Duration(milliseconds: reduceMotion ? 180 : 260),
    pageBuilder: (_, _, _) => const _PrivacyConsentDialog(),
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: reduceMotion ? Curves.easeOutCubic : Curves.easeOutBack,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(
            begin: reduceMotion ? 0.98 : 0.92,
            end: 1,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
  return accepted == true;
}

class _PrivacyConsentDialog extends StatefulWidget {
  const _PrivacyConsentDialog();

  @override
  State<_PrivacyConsentDialog> createState() => _PrivacyConsentDialogState();
}

class _PrivacyConsentDialogState extends State<_PrivacyConsentDialog> {
  late final TapGestureRecognizer _privacyPolicyRecognizer;

  @override
  void initState() {
    super.initState();
    _privacyPolicyRecognizer = TapGestureRecognizer()
      ..onTap = () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
        );
      };
  }

  @override
  void dispose() {
    _privacyPolicyRecognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark
        ? Colors.white.withValues(alpha: 0.9)
        : Colors.black87;
    final mutedColor = isDark ? Colors.white60 : Colors.black54;
    final linkColor = const Color(0xFF1E88E5);

    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: NexusGlassSurface(
            useNativeIosGlass: false,
            borderRadius: const BorderRadius.all(
              Radius.circular(NexusGlassTokens.panelRadius),
            ),
            configuration: const NexusGlassConfiguration(
              tint: Color(0xC41C1C1E),
              borderOpacity: 0.10,
              innerHighlightOpacity: 0.08,
              shadowOpacity: 0.36,
              blurSigma: 28,
            ),
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Согласие с политикой',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text.rich(
                    TextSpan(
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.5,
                        color: textColor,
                      ),
                      children: [
                        const TextSpan(
                          text: 'Чтобы продолжить, подтвердите, что прочитали ',
                        ),
                        TextSpan(
                          text: 'политику конфиденциальности',
                          style: TextStyle(
                            color: linkColor,
                            decoration: TextDecoration.underline,
                            decorationColor: linkColor,
                          ),
                          recognizer: _privacyPolicyRecognizer,
                        ),
                        const TextSpan(text: '.'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: mutedColor,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text(
                          'Отказаться',
                          style: TextStyle(fontSize: 14.5),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: linkColor,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text(
                          'Принимаю',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
