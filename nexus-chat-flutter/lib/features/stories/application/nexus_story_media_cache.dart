import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../domain/nexus_story_models.dart';

@immutable
class NexusStoryCacheKey {
  NexusStoryCacheKey({required String storyId, required String resourceId})
    : storyId = storyId.trim(),
      resourceId = resourceId.trim() {
    if (this.storyId.isEmpty || this.resourceId.isEmpty) {
      throw ArgumentError('Story cache key parts cannot be empty.');
    }
  }

  final String storyId;
  final String resourceId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryCacheKey &&
          storyId == other.storyId &&
          resourceId == other.resourceId;

  @override
  int get hashCode => Object.hash(storyId, resourceId);

  @override
  String toString() => '$storyId::$resourceId';
}

enum NexusStoryCacheEvictionReason {
  capacity,
  replaced,
  expired,
  accessRevoked,
  deleted,
  memoryPressure,
  explicit,
}

typedef NexusStoryCacheEvictionCallback<T> =
    void Function(
      NexusStoryCacheKey key,
      T value,
      NexusStoryCacheEvictionReason reason,
    );

class NexusStoryDownloadRegistration {
  NexusStoryDownloadRegistration._(this._onDispose);

  void Function()? _onDispose;

  void dispose() {
    final callback = _onDispose;
    _onDispose = null;
    callback?.call();
  }
}

abstract final class NexusStoryCachePolicy {
  static bool allowsPersistentStorage(NexusStoryItem story) {
    // Restricted and explicitly exception-based audiences remain memory-only.
    return !story.privacy.isRestricted;
  }
}

class NexusStoryMediaCache<T> {
  NexusStoryMediaCache({
    required this.maximumEntryCount,
    required this.maximumCostBytes,
    this.onEvict,
  }) {
    if (maximumEntryCount <= 0 || maximumCostBytes <= 0) {
      throw ArgumentError('Story cache budgets must be positive.');
    }
  }

  final int maximumEntryCount;
  final int maximumCostBytes;
  final NexusStoryCacheEvictionCallback<T>? onEvict;
  final LinkedHashMap<NexusStoryCacheKey, _NexusStoryCacheEntry<T>> _entries =
      LinkedHashMap<NexusStoryCacheKey, _NexusStoryCacheEntry<T>>();
  final Map<String, Map<int, void Function()>> _downloadCancellations =
      <String, Map<int, void Function()>>{};

  int _totalCostBytes = 0;
  int _nextDownloadRegistration = 0;

  int get length => _entries.length;
  int get totalCostBytes => _totalCostBytes;
  Iterable<NexusStoryCacheKey> get keys =>
      List<NexusStoryCacheKey>.unmodifiable(_entries.keys);

  bool contains(NexusStoryCacheKey key) => _entries.containsKey(key);

  bool isPersistentStorageAllowed(NexusStoryItem story) =>
      NexusStoryCachePolicy.allowsPersistentStorage(story);

  void put({
    required NexusStoryCacheKey key,
    required NexusStoryItem story,
    required T value,
    required int costBytes,
  }) {
    if (key.storyId != story.id) {
      throw ArgumentError('Cache key and story identifiers do not match.');
    }
    if (costBytes <= 0) {
      throw ArgumentError.value(costBytes, 'costBytes', 'Must be positive.');
    }

    final replaced = _entries.remove(key);
    if (replaced != null) {
      _totalCostBytes -= replaced.costBytes;
      onEvict?.call(
        key,
        replaced.value,
        NexusStoryCacheEvictionReason.replaced,
      );
    }

    _entries[key] = _NexusStoryCacheEntry<T>(
      value: value,
      costBytes: costBytes,
      expiresAt: story.expiresAt,
      restricted: story.privacy.isRestricted,
      persistentStorageAllowed: NexusStoryCachePolicy.allowsPersistentStorage(
        story,
      ),
    );
    _totalCostBytes += costBytes;
    _trimToBudget();
  }

  T? get(NexusStoryCacheKey key, {DateTime? serverNow}) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    final now = serverNow?.toUtc();
    if (now != null &&
        entry.expiresAt != null &&
        !entry.expiresAt!.isAfter(now)) {
      _totalCostBytes -= entry.costBytes;
      onEvict?.call(key, entry.value, NexusStoryCacheEvictionReason.expired);
      return null;
    }

    // Reinsert to mark this entry as most recently used.
    _entries[key] = entry;
    return entry.value;
  }

  bool persistentStorageAllowedForKey(NexusStoryCacheKey key) =>
      _entries[key]?.persistentStorageAllowed ?? false;

  NexusStoryDownloadRegistration registerDownload({
    required String storyId,
    required void Function() cancel,
  }) {
    final normalized = storyId.trim();
    if (normalized.isEmpty) throw ArgumentError.value(storyId, 'storyId');
    final registrationId = _nextDownloadRegistration++;
    final registrations = _downloadCancellations.putIfAbsent(
      normalized,
      () => <int, void Function()>{},
    );
    registrations[registrationId] = cancel;
    return NexusStoryDownloadRegistration._(() {
      final current = _downloadCancellations[normalized];
      current?.remove(registrationId);
      if (current?.isEmpty == true) _downloadCancellations.remove(normalized);
    });
  }

  void invalidateAccess(String storyId) {
    final normalized = storyId.trim();
    _cancelDownloads(normalized);
    _removeStory(normalized, NexusStoryCacheEvictionReason.accessRevoked);
  }

  void removeStory(String storyId) {
    final normalized = storyId.trim();
    _cancelDownloads(normalized);
    _removeStory(normalized, NexusStoryCacheEvictionReason.deleted);
  }

  void remove(NexusStoryCacheKey key) {
    _removeKey(key, NexusStoryCacheEvictionReason.explicit);
  }

  void removeExpired(DateTime serverNow) {
    final now = serverNow.toUtc();
    final expired = _entries.entries
        .where(
          (entry) =>
              entry.value.expiresAt != null &&
              !entry.value.expiresAt!.isAfter(now),
        )
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final key in expired) {
      _cancelDownloads(key.storyId);
      _removeKey(key, NexusStoryCacheEvictionReason.expired);
    }
  }

  void handleMemoryPressure() {
    final keys = _entries.keys.toList(growable: false);
    for (final key in keys) {
      _removeKey(key, NexusStoryCacheEvictionReason.memoryPressure);
    }
  }

  void clear() {
    final keys = _entries.keys.toList(growable: false);
    for (final key in keys) {
      _removeKey(key, NexusStoryCacheEvictionReason.explicit);
    }
    for (final storyId in _downloadCancellations.keys.toList()) {
      _cancelDownloads(storyId);
    }
  }

  void _trimToBudget() {
    while (_entries.length > maximumEntryCount ||
        _totalCostBytes > maximumCostBytes) {
      final oldestKey = _entries.keys.first;
      _removeKey(oldestKey, NexusStoryCacheEvictionReason.capacity);
    }
  }

  void _removeStory(String storyId, NexusStoryCacheEvictionReason reason) {
    final keys = _entries.keys
        .where((key) => key.storyId == storyId)
        .toList(growable: false);
    for (final key in keys) {
      _removeKey(key, reason);
    }
  }

  void _removeKey(
    NexusStoryCacheKey key,
    NexusStoryCacheEvictionReason reason,
  ) {
    final entry = _entries.remove(key);
    if (entry == null) return;
    _totalCostBytes -= entry.costBytes;
    onEvict?.call(key, entry.value, reason);
  }

  void _cancelDownloads(String storyId) {
    final callbacks = _downloadCancellations.remove(storyId)?.values.toList();
    if (callbacks == null) return;
    for (final cancel in callbacks) {
      cancel();
    }
  }
}

@immutable
class _NexusStoryCacheEntry<T> {
  const _NexusStoryCacheEntry({
    required this.value,
    required this.costBytes,
    required this.expiresAt,
    required this.restricted,
    required this.persistentStorageAllowed,
  });

  final T value;
  final int costBytes;
  final DateTime? expiresAt;
  final bool restricted;
  final bool persistentStorageAllowed;
}
