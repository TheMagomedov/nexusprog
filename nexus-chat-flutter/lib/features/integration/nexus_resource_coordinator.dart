import 'dart:async';

import 'package:flutter/foundation.dart';

enum NexusResourceActivity {
  idle,
  chatPeek,
  swipeReply,
  threadScreen,
  notificationSheet,
  forwarding,
  quickForward,
  downloading,
  uploading,
  twitchStream,
  twitchMiniPlayer,
  systemPictureInPicture,
  videoPlayback,
  audioPlayback,
  oneTimeMedia,
  voiceRecording,
  videoRecording,
}

@immutable
class NexusUnifiedResourceBudget {
  const NexusUnifiedResourceBudget({
    this.maxActiveAudioSessions = 1,
    this.maxActiveTwitchWebViews = 1,
    this.maxLiveVideoPlayers = 1,
    this.maxForegroundTransfers = 3,
    this.maxBackgroundTransfers = 2,
    this.maxAnimatedForwardCards = 1,
    this.allowDynamicGlass = true,
  }) : assert(maxActiveAudioSessions >= 0),
       assert(maxActiveTwitchWebViews >= 0),
       assert(maxLiveVideoPlayers >= 0),
       assert(maxForegroundTransfers >= 0),
       assert(maxBackgroundTransfers >= 0),
       assert(maxAnimatedForwardCards >= 0);

  final int maxActiveAudioSessions;
  final int maxActiveTwitchWebViews;
  final int maxLiveVideoPlayers;
  final int maxForegroundTransfers;
  final int maxBackgroundTransfers;
  final int maxAnimatedForwardCards;
  final bool allowDynamicGlass;

  NexusUnifiedResourceBudget resolve({
    required bool lowPowerMode,
    required bool thermallyConstrained,
  }) {
    if (!lowPowerMode && !thermallyConstrained) return this;
    return NexusUnifiedResourceBudget(
      maxActiveAudioSessions: maxActiveAudioSessions,
      maxActiveTwitchWebViews: maxActiveTwitchWebViews.clamp(0, 1),
      maxLiveVideoPlayers: maxLiveVideoPlayers.clamp(0, 1),
      maxForegroundTransfers: maxForegroundTransfers.clamp(1, 2),
      maxBackgroundTransfers: thermallyConstrained
          ? 0
          : maxBackgroundTransfers.clamp(0, 1),
      maxAnimatedForwardCards: 0,
      allowDynamicGlass: false,
    );
  }
}

@immutable
class NexusResourcePermit {
  const NexusResourcePermit({
    required this.activity,
    required this.ownerId,
    required this.granted,
    this.denialReason,
  });

  final NexusResourceActivity activity;
  final String ownerId;
  final bool granted;
  final String? denialReason;
}

@immutable
class NexusResourceSnapshot {
  const NexusResourceSnapshot({
    required this.active,
    required this.budget,
    required this.lowPowerMode,
    required this.thermallyConstrained,
    required this.twitchActive,
  });

  final Map<NexusResourceActivity, Set<String>> active;
  final NexusUnifiedResourceBudget budget;
  final bool lowPowerMode;
  final bool thermallyConstrained;
  final bool twitchActive;

  int count(NexusResourceActivity activity) => active[activity]?.length ?? 0;
}

enum NexusNetworkWorkKind {
  currentMessageUpload,
  userImmediateTransfer,
  twitchPlayback,
  foregroundDownload,
  thumbnail,
  backgroundUpload,
  backgroundDownload,
  scheduledTransfer,
}

class NexusNetworkBudgetDecision {
  const NexusNetworkBudgetDecision({
    required this.priority,
    required this.maximumConcurrent,
    required this.suspended,
  });

  final int priority;
  final int maximumConcurrent;
  final bool suspended;
}

/// Bandwidth policy only changes queue priority/concurrency. It never creates
/// or owns a second network task.
class NexusNetworkBudget {
  const NexusNetworkBudget();

  NexusNetworkBudgetDecision resolve(
    NexusNetworkWorkKind kind, {
    required bool twitchActive,
    required bool twitchBuffering,
    required bool constrainedNetwork,
    required NexusUnifiedResourceBudget resources,
  }) {
    final base = switch (kind) {
      NexusNetworkWorkKind.currentMessageUpload => 900,
      NexusNetworkWorkKind.userImmediateTransfer => 850,
      NexusNetworkWorkKind.twitchPlayback => 800,
      NexusNetworkWorkKind.foregroundDownload => 650,
      NexusNetworkWorkKind.thumbnail => 450,
      NexusNetworkWorkKind.backgroundUpload => 300,
      NexusNetworkWorkKind.backgroundDownload => 250,
      NexusNetworkWorkKind.scheduledTransfer => 200,
    };
    final background =
        kind == NexusNetworkWorkKind.backgroundUpload ||
        kind == NexusNetworkWorkKind.backgroundDownload ||
        kind == NexusNetworkWorkKind.scheduledTransfer;
    final thumbnail = kind == NexusNetworkWorkKind.thumbnail;
    var penalty = 0;
    if (twitchActive && background) {
      penalty += twitchBuffering ? 300 : 120;
    } else if (twitchActive && thumbnail) {
      penalty += twitchBuffering ? 180 : 80;
    }
    if (constrainedNetwork && background) {
      penalty += 180;
    } else if (constrainedNetwork && thumbnail) {
      penalty += 100;
    }
    final maximum = background
        ? resources.maxBackgroundTransfers
        : resources.maxForegroundTransfers;
    return NexusNetworkBudgetDecision(
      priority: (base - penalty).clamp(0, 1000),
      maximumConcurrent: maximum,
      suspended: maximum == 0,
    );
  }
}

/// One arbitration point for scarce Nexus resources. AVAudioSession remains
/// owned exclusively by MediaSessionCoordinator; this actor-like coordinator
/// only grants product-level permits and transfer/webview budgets.
class NexusResourceCoordinator {
  NexusResourceCoordinator({
    NexusUnifiedResourceBudget budget = const NexusUnifiedResourceBudget(),
  }) : _baseBudget = budget,
       snapshot = ValueNotifier<NexusResourceSnapshot>(
         NexusResourceSnapshot(
           active: const <NexusResourceActivity, Set<String>>{},
           budget: budget,
           lowPowerMode: false,
           thermallyConstrained: false,
           twitchActive: false,
         ),
       );

  /// Process-wide resource arbiter used by the application shell and feature
  /// coordinators. Tests and isolated flows may still inject their own
  /// instance; production must not create one arbiter per screen.
  static final NexusResourceCoordinator instance = NexusResourceCoordinator();

  final NexusUnifiedResourceBudget _baseBudget;
  final Map<NexusResourceActivity, Set<String>> _active =
      <NexusResourceActivity, Set<String>>{};
  final ValueNotifier<NexusResourceSnapshot> snapshot;
  Future<void> _tail = Future<void>.value();
  bool _lowPowerMode = false;
  bool _thermallyConstrained = false;

  NexusUnifiedResourceBudget get effectiveBudget => _baseBudget.resolve(
    lowPowerMode: _lowPowerMode,
    thermallyConstrained: _thermallyConstrained,
  );

  Future<NexusResourcePermit> request(
    NexusResourceActivity activity, {
    String ownerId = 'global',
  }) {
    final completer = Completer<NexusResourcePermit>();
    _serialize(() async {
      final owner = ownerId.trim().isEmpty ? 'global' : ownerId.trim();
      final denial = _denial(activity, owner);
      if (denial != null) {
        completer.complete(
          NexusResourcePermit(
            activity: activity,
            ownerId: owner,
            granted: false,
            denialReason: denial,
          ),
        );
        return;
      }
      _active.putIfAbsent(activity, () => <String>{}).add(owner);
      _publish();
      completer.complete(
        NexusResourcePermit(activity: activity, ownerId: owner, granted: true),
      );
    });
    return completer.future;
  }

  Future<void> release(
    NexusResourceActivity activity, {
    String ownerId = 'global',
  }) => _serialize(() async {
    final owners = _active[activity];
    owners?.remove(ownerId.trim().isEmpty ? 'global' : ownerId.trim());
    if (owners?.isEmpty == true) _active.remove(activity);
    _publish();
  });

  Future<void> releasePermit(NexusResourcePermit permit) =>
      release(permit.activity, ownerId: permit.ownerId);

  Future<void> updateEnvironment({
    required bool lowPowerMode,
    required bool thermallyConstrained,
  }) => _serialize(() async {
    _lowPowerMode = lowPowerMode;
    _thermallyConstrained = thermallyConstrained;
    _publish();
  });

  String? _denial(NexusResourceActivity activity, String ownerId) {
    final budget = effectiveBudget;
    final currentOwners = _active[activity] ?? const <String>{};
    if (currentOwners.contains(ownerId)) return null;
    switch (activity) {
      case NexusResourceActivity.twitchStream:
      case NexusResourceActivity.twitchMiniPlayer:
        final twitchOwners = <String>{
          ...?_active[NexusResourceActivity.twitchStream],
          ...?_active[NexusResourceActivity.twitchMiniPlayer],
          ...?_active[NexusResourceActivity.systemPictureInPicture],
        };
        if (!twitchOwners.contains(ownerId) &&
            twitchOwners.length >= budget.maxActiveTwitchWebViews) {
          return 'Only one Twitch WebView may be active';
        }
      case NexusResourceActivity.systemPictureInPicture:
        final videoSessionOwners = <String>{
          ...?_active[NexusResourceActivity.twitchStream],
          ...?_active[NexusResourceActivity.twitchMiniPlayer],
          ...?_active[NexusResourceActivity.systemPictureInPicture],
        };
        if (!videoSessionOwners.contains(ownerId) &&
            videoSessionOwners.isNotEmpty) {
          return 'Another video session already owns system PiP';
        }
      case NexusResourceActivity.quickForward:
        // maxAnimatedForwardCards controls choreography quality, never access
        // to forwarding itself. Low Power Mode uses the same flow with a
        // simple fade and a zero-card animation budget.
        break;
      case NexusResourceActivity.downloading:
      case NexusResourceActivity.uploading:
        final transfers =
            (_active[NexusResourceActivity.downloading]?.length ?? 0) +
            (_active[NexusResourceActivity.uploading]?.length ?? 0);
        if (transfers >= budget.maxForegroundTransfers) {
          return 'Foreground transfer budget is exhausted';
        }
      case NexusResourceActivity.videoPlayback:
        if (currentOwners.length >= budget.maxLiveVideoPlayers) {
          return 'Video player budget is exhausted';
        }
      case NexusResourceActivity.idle:
      case NexusResourceActivity.chatPeek:
      case NexusResourceActivity.swipeReply:
      case NexusResourceActivity.threadScreen:
      case NexusResourceActivity.notificationSheet:
      case NexusResourceActivity.forwarding:
      case NexusResourceActivity.audioPlayback:
      case NexusResourceActivity.oneTimeMedia:
      case NexusResourceActivity.voiceRecording:
      case NexusResourceActivity.videoRecording:
        break;
    }
    return null;
  }

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _tail.catchError((Object _) {}).then((_) => operation());
    _tail = next;
    return next;
  }

  void _publish() {
    final immutable = <NexusResourceActivity, Set<String>>{
      for (final entry in _active.entries)
        entry.key: Set<String>.unmodifiable(entry.value),
    };
    snapshot.value = NexusResourceSnapshot(
      active: Map<NexusResourceActivity, Set<String>>.unmodifiable(immutable),
      budget: effectiveBudget,
      lowPowerMode: _lowPowerMode,
      thermallyConstrained: _thermallyConstrained,
      twitchActive:
          (_active[NexusResourceActivity.twitchStream]?.isNotEmpty ?? false) ||
          (_active[NexusResourceActivity.twitchMiniPlayer]?.isNotEmpty ??
              false) ||
          (_active[NexusResourceActivity.systemPictureInPicture]?.isNotEmpty ??
              false),
    );
  }

  void dispose() => snapshot.dispose();
}
