import 'package:flutter/material.dart';

import '../design_system/nexus_glass.dart';
import 'native_liquid_glass_controls.dart';

const chatComposerRootKey = ValueKey<String>('chat-composer-root');
const chatComposerControlsKey = ValueKey<String>('chat-composer-controls');
const chatComposerInputCapsuleKey = ValueKey<String>(
  'chat-composer-input-capsule',
);
const chatComposerGlassLayerKey = ValueKey<String>('chat-composer-glass-layer');
const chatComposerAttachmentKey = ValueKey<String>('chat-composer-attachment');
const chatComposerVideoKey = ValueKey<String>('chat-composer-video');
const chatComposerMicrophoneKey = ValueKey<String>('chat-composer-microphone');
const double chatComposerMinimumHeight = 44;

/// Transparent layout boundary for the composer controls.
///
/// It intentionally adds no material, border or blur of its own: attachment,
/// input, video and microphone controls each render their own independent
/// surface instead of sitting inside a second full-width panel.
class ChatComposerControlStrip extends StatelessWidget {
  const ChatComposerControlStrip({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The chat list may repaint while scrolling; composer chrome does not.
    return RepaintBoundary(
      child: KeyedSubtree(key: chatComposerControlsKey, child: child),
    );
  }
}

/// Calm, neutral capsule used only behind the message [TextField].
///
/// Focus slightly increases the neutral border contrast but never applies the
/// app accent, avoiding the bright blue outline seen in the old composer.
class ChatComposerInputCapsule extends StatelessWidget {
  const ChatComposerInputCapsule({
    super.key,
    required this.focusNode,
    required this.isDark,
    required this.child,
  });

  final FocusNode focusNode;
  final bool isDark;
  final Widget child;

  Color _borderColor(bool focused, {required bool increaseContrast}) {
    final alpha = increaseContrast
        ? (focused ? 0.28 : 0.22)
        : (focused ? 0.16 : 0.09);
    if (isDark) {
      return Colors.white.withValues(alpha: alpha);
    }
    return Colors.black.withValues(alpha: alpha * 0.82);
  }

  @override
  Widget build(BuildContext context) {
    // The application theme intentionally fills ordinary form fields. The
    // composer owns its glass surface, so letting that InputDecorationTheme
    // leak in would paint a second, rectangular fill above this capsule.
    final isolatedTheme = Theme.of(context).copyWith(
      inputDecorationTheme: const InputDecorationTheme(
        filled: false,
        fillColor: Colors.transparent,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        isDense: true,
        contentPadding: EdgeInsets.zero,
      ),
    );

    return Theme(
      data: isolatedTheme,
      child: AnimatedBuilder(
        animation: focusNode,
        builder: (context, _) {
          final environment = NexusGlassEnvironment.of(context);
          final solid = environment.reduceTransparency;
          final simplified = solid || environment.lowPowerMode;
          final radius = BorderRadius.circular(NexusGlassTokens.panelRadius);
          return RepaintBoundary(
            child: AnimatedContainer(
              key: chatComposerInputCapsuleKey,
              constraints: const BoxConstraints(
                minHeight: chatComposerMinimumHeight,
              ),
              duration: environment.reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: simplified
                    ? (isDark
                          ? (solid
                                ? NexusGlassTokens.groupedSurface
                                : const Color(0xE617181D))
                          : const Color(0xFFF1F1F4))
                    : Colors.transparent,
                borderRadius: radius,
                border: Border.all(
                  color: _borderColor(
                    focusNode.hasFocus,
                    increaseContrast: environment.increaseContrast,
                  ),
                  width: environment.increaseContrast ? 1.1 : 0.75,
                ),
                boxShadow: [
                  BoxShadow(
                    color: NexusGlassTokens.shadow.withValues(
                      alpha: isDark ? 0.20 : 0.07,
                    ),
                    blurRadius: simplified ? 10 : 18,
                    spreadRadius: -10,
                    offset: const Offset(0, 7),
                  ),
                ],
              ),
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  if (!simplified)
                    Positioned.fill(
                      child: NativeLiquidGlassSurface(
                        key: chatComposerGlassLayerKey,
                        height: chatComposerMinimumHeight,
                        borderRadius: radius,
                      ),
                    ),
                  if (!simplified)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedContainer(
                          duration: environment.reduceMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          decoration: BoxDecoration(
                            borderRadius: radius,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: isDark
                                  ? (focusNode.hasFocus
                                        ? const <Color>[
                                            Color(0x5C252B35),
                                            Color(0x8013151A),
                                          ]
                                        : const <Color>[
                                            Color(0x4D222731),
                                            Color(0x7513151A),
                                          ])
                                  : const [
                                      Color(0x52FFFFFF),
                                      Color(0x36F2F4F8),
                                    ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (!simplified)
                    Positioned(
                      left: 18,
                      right: 18,
                      top: 0,
                      height: 1,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.transparent,
                                Colors.white.withValues(
                                  alpha: environment.increaseContrast
                                      ? 0.24
                                      : (focusNode.hasFocus ? 0.19 : 0.14),
                                ),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  child,
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Decoration for the composer field itself.
///
/// Every visual surface is painted by [ChatComposerInputCapsule]. Keeping all
/// fill and border values explicit here also protects the field if it is moved
/// below another locally themed subtree in the future.
InputDecoration chatComposerTextFieldDecoration({
  required String hintText,
  required TextStyle hintStyle,
}) {
  return InputDecoration(
    hintText: hintText,
    hintStyle: hintStyle,
    filled: false,
    fillColor: Colors.transparent,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
  );
}
