import 'package:flutter/foundation.dart';

import '../presentation/one_time_recorded_note_viewers.dart';
import 'native_one_time_media.dart';
import 'one_time_recorded_note_runtime.dart';

/// App-composition boundary for the secure native/backend dependencies.
///
/// Chat UI never constructs a weakened fallback. A production runtime is
/// installed only after device key agreement, protected streaming I/O and the
/// encrypted upload transport are available for the current account.
@immutable
final class OneTimeRecordedNoteHostBinding {
  const OneTimeRecordedNoteHostBinding({
    required this.runtime,
    this.rendererBuilder = nativeOneTimeMediaRendererBuilder,
  });

  final OneTimeRecordedNoteRuntime runtime;
  final OneTimeMediaRendererBuilder rendererBuilder;
}

final class OneTimeRecordedNoteHost {
  OneTimeRecordedNoteHost._();

  static final OneTimeRecordedNoteHost instance = OneTimeRecordedNoteHost._();

  final Map<String, OneTimeRecordedNoteHostBinding> _bindings =
      <String, OneTimeRecordedNoteHostBinding>{};

  OneTimeRecordedNoteHostBinding? bindingFor(String accountId) {
    final normalized = accountId.trim();
    return normalized.isEmpty ? null : _bindings[normalized];
  }

  /// Installs a runtime only after process-residue cleanup has completed. A
  /// caller should await this during authenticated account bootstrap; until
  /// then one-time capabilities remain fail-closed in chat UI.
  Future<void> install({
    required String accountId,
    required OneTimeRecordedNoteHostBinding binding,
    bool cleanupLaunchResidue = true,
  }) async {
    final normalized = accountId.trim();
    if (normalized.isEmpty) throw ArgumentError.value(accountId, 'accountId');
    if (cleanupLaunchResidue) {
      await binding.runtime.cleanupAfterCrash();
    }
    _bindings[normalized] = binding;
  }

  Future<void> remove({
    required String accountId,
    bool cleanupSecureFiles = true,
  }) async {
    final binding = _bindings.remove(accountId.trim());
    if (binding != null && cleanupSecureFiles) {
      await binding.runtime.cleanupOnLogout();
    }
  }

  Future<void> cleanupAfterCrash(String accountId) async {
    await bindingFor(accountId)?.runtime.cleanupAfterCrash();
  }
}
