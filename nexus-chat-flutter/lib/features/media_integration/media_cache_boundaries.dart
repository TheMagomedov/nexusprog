import 'package:flutter/foundation.dart';

enum NexusMediaCachePartition {
  normalVoice,
  normalVideo,
  pictureInPicture,
  oneTimeEncrypted,
  oneTimePlaintextTemporary,
  avatar,
}

enum NexusMediaResourceClass {
  normalVoice,
  normalVideo,
  oneTimeVoiceEncrypted,
  oneTimeVoicePlaintext,
  oneTimeVideoEncrypted,
  oneTimeVideoPlaintext,
  avatar,
}

/// Central fail-closed boundary for disk and decoded-resource caches.
abstract final class NexusMediaCachePolicy {
  static bool allows(
    NexusMediaResourceClass resource,
    NexusMediaCachePartition partition,
  ) => switch (resource) {
    NexusMediaResourceClass.normalVoice =>
      partition == NexusMediaCachePartition.normalVoice,
    NexusMediaResourceClass.normalVideo =>
      partition == NexusMediaCachePartition.normalVideo ||
          partition == NexusMediaCachePartition.pictureInPicture,
    NexusMediaResourceClass.oneTimeVoiceEncrypted ||
    NexusMediaResourceClass.oneTimeVideoEncrypted =>
      partition == NexusMediaCachePartition.oneTimeEncrypted,
    NexusMediaResourceClass.oneTimeVoicePlaintext ||
    NexusMediaResourceClass.oneTimeVideoPlaintext =>
      partition == NexusMediaCachePartition.oneTimePlaintextTemporary,
    NexusMediaResourceClass.avatar =>
      partition == NexusMediaCachePartition.avatar,
  };

  static void requireAllowed(
    NexusMediaResourceClass resource,
    NexusMediaCachePartition partition,
  ) {
    if (!allows(resource, partition)) {
      throw NexusMediaCacheViolation(resource, partition);
    }
  }
}

@immutable
final class NexusMediaCacheViolation implements Exception {
  const NexusMediaCacheViolation(this.resource, this.partition);

  final NexusMediaResourceClass resource;
  final NexusMediaCachePartition partition;

  @override
  String toString() =>
      'NexusMediaCacheViolation(${resource.name} -> ${partition.name})';
}
