import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Product tokens shared by Stories, Replies, media editing and chat chrome.
/// Content (messages and media) remains visually neutral; these values are for
/// controls, transitions and transient surfaces.
abstract final class NexusColorTokens {
  static const canvas = Color(0xFF000000);
  static const surface = Color(0xFF111216);
  static const elevatedSurface = Color(0xFF1C1C1E);
  static const primaryText = Color(0xFFF5F5F7);
  static const secondaryText = Color(0xFF8E8E93);
  static const blue = Color(0xFF0A84FF);
  static const cyan = Color(0xFF32ADE6);
  static const closeFriends = Color(0xFF30D158);
  static const destructive = Color(0xFFFF453A);
  static const warning = Color(0xFFFF9F0A);
  static const separator = Color(0x1FFFFFFF);
  static const seenRing = Color(0xFF65656B);
}

abstract final class NexusTypographyTokens {
  static const title = TextStyle(
    fontSize: 20,
    height: 1.15,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.35,
  );
  static const headline = TextStyle(
    fontSize: 17,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
  );
  static const body = TextStyle(
    fontSize: 16,
    height: 1.25,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
  );
  static const caption = TextStyle(
    fontSize: 13,
    height: 1.2,
    fontWeight: FontWeight.w600,
  );
  static const metadata = TextStyle(
    fontSize: 11,
    height: 1.15,
    fontWeight: FontWeight.w600,
  );
}

abstract final class NexusSpacingTokens {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
  static const double minimumTouchTarget = 44;
}

abstract final class NexusCornerTokens {
  static const double compact = 12;
  static const double control = 18;
  static const double panel = 24;
  static const double sheet = 30;
  static const double media = 20;
  static const double capsule = 999;
}

abstract final class NexusMotionTokens {
  static const Duration instantFeedback = Duration(milliseconds: 90);
  static const Duration control = Duration(milliseconds: 180);
  static const Duration reflow = Duration(milliseconds: 320);
  static const Duration rail = Duration(milliseconds: 340);
  static const Duration hero = Duration(milliseconds: 380);
  static const Duration reduceMotion = Duration(milliseconds: 190);
  static const double springResponse = 0.42;
  static const double springDampingFraction = 0.88;
  static const Curve standard = Cubic(0.22, 1, 0.36, 1);
  static const Curve emphasized = Cubic(0.16, 1, 0.3, 1);

  static Duration resolved(Duration normal, {required bool reduceMotion}) =>
      reduceMotion ? NexusMotionTokens.reduceMotion : normal;
}

enum NexusHaptic { selection, light, medium, success, warning, error }

abstract final class NexusHapticTokens {
  static Future<void> perform(NexusHaptic haptic) => switch (haptic) {
    NexusHaptic.selection => HapticFeedback.selectionClick(),
    NexusHaptic.light => HapticFeedback.lightImpact(),
    NexusHaptic.medium => HapticFeedback.mediumImpact(),
    NexusHaptic.success => HapticFeedback.mediumImpact(),
    NexusHaptic.warning => HapticFeedback.heavyImpact(),
    NexusHaptic.error => HapticFeedback.vibrate(),
  };
}

/// Stable z-order. Do not derive order from OverlayEntry insertion time.
abstract final class NexusZIndexTokens {
  static const double background = 0;
  static const double screenContent = 100;
  static const double messageList = 200;
  static const double threadSummary = 250;
  static const double storyRail = 275;
  static const double transferProgress = 300;
  static const double contentLocalOverlay = 325;
  static const double readReceiptHighlight = 350;
  static const double replySwipeControl = 360;
  static const double replyTransition = 375;
  static const double dustDeletion = 400;
  static const double sendTransition = 425;
  static const double forwardTransition = 450;
  static const double composer = 500;
  // Geometry of the existing bottom navigation is untouched. Only its stable
  // ownership layer sits above the chat-local composer, as required by the
  // application shell; fullscreen workspaces can hide both without rebuilding
  // either widget.
  static const double bottomTabBar = 550;
  static const double twitchMiniPlayer = 600;
  static const double chatPeek = 625;
  static const double messageEditOverlay = 650;
  static const double quickForwardSheet = 675;
  static const double fullForwardPreview = 700;
  static const double threadScreen = 725;
  static const double mediaEditor = 750;
  static const double fullscreenVideo = 775;
  static const double ephemeralTimerSelector = 800;
  static const double protectedViewer = 850;
  static const double oneTimeViewer = 875;
  static const double storyHeroTransition = 900;
  static const double scheduledMessageSheet = 925;
  static const double attachmentSheet = 950;
  static const double reactionPicker = 975;
  static const double browserWorkspace = 1000;
  static const double browserTabSwitcher = 1025;
  static const double readReceiptSheet = 1050;
  static const double contextMenu = 1075;
  static const double quickViewMenu = 1100;
  static const double documentPasswordSheet = 1125;
  static const double twitchFullscreenViewer = 1150;
  static const double notificationSheet = 1175;
  static const double alert = 1200;
  static const double systemCritical = 1300;
}
