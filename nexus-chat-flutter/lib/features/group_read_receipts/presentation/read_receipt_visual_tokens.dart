import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';

/// Visual constants local to read details.
///
/// The sheet intentionally reuses Nexus system tokens, but keeps its denser
/// information layout in one place so rows do not drift as the feature grows.
abstract final class ReadReceiptVisualTokens {
  static const double sheetRadius = NexusGlassTokens.sheetRadius;
  static const double horizontalInset = 16;
  static const double compactRowHeight = 58;
  static const double participantRowHeight = 68;
  static const double avatarRadius = 22;
  static const double iconTarget = 48;
  static const double searchHeight = 48;

  static const Duration feedbackDuration = NexusMotionTokens.control;
  static const Duration listInsertionDuration = Duration(milliseconds: 280);
  static const Duration sheetResizeDuration = NexusMotionTokens.reflow;
  static const Curve motionCurve = NexusMotionTokens.standard;

  static Color separator(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return (brightness == Brightness.dark ? Colors.white : Colors.black)
        .withValues(alpha: brightness == Brightness.dark ? 0.09 : 0.08);
  }

  static Color secondary(BuildContext context) =>
      Theme.of(context).colorScheme.onSurfaceVariant;

  static Color subtleFill(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return (brightness == Brightness.dark ? Colors.white : Colors.black)
        .withValues(alpha: brightness == Brightness.dark ? 0.055 : 0.045);
  }
}
