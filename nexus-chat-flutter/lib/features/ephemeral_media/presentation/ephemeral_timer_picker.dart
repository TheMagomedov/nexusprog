import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/ephemeral_media_models.dart';

class EphemeralTimerPicker extends StatefulWidget {
  EphemeralTimerPicker({
    super.key,
    required List<int> availableSeconds,
    required this.initialPolicy,
    required this.onConfirm,
    required this.onCancel,
    this.onSelectionChanged,
    this.transparentSurface = false,
  }) : availableSeconds = _validatedSeconds(availableSeconds);

  final List<int> availableSeconds;
  final EphemeralMediaPolicy initialPolicy;
  final ValueChanged<EphemeralMediaPolicy> onConfirm;
  final VoidCallback onCancel;
  final ValueChanged<EphemeralMediaPolicy>? onSelectionChanged;
  final bool transparentSurface;

  @override
  State<EphemeralTimerPicker> createState() => _EphemeralTimerPickerState();
}

class _EphemeralTimerPickerState extends State<EphemeralTimerPicker> {
  late EphemeralMediaPolicy _selected = widget.initialPolicy;

  void _select(EphemeralMediaPolicy value) {
    if (value == _selected) return;
    setState(() => _selected = value);
    HapticFeedback.selectionClick();
    widget.onSelectionChanged?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Material(
        color: widget.transparentSurface
            ? Colors.transparent
            : theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      'Исчезающее медиа',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Фото или видео исчезнет после открытия. Nexus может '
                      'обнаружить некоторые виды захвата экрана, но не может '
                      'полностью предотвратить копирование другим устройством.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: <Widget>[
                    _PolicyTile(
                      key: const Key('ephemeral-policy-view-once'),
                      title: 'Один просмотр',
                      selected: _selected is ViewOnceEphemeralPolicy,
                      onTap: () => _select(const ViewOnceEphemeralPolicy()),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(8, 14, 8, 5),
                      child: Text('ТАЙМЕР'),
                    ),
                    for (final seconds in widget.availableSeconds)
                      _PolicyTile(
                        key: Key('ephemeral-policy-$seconds'),
                        title: _durationLabel(seconds),
                        selected:
                            _selected is TimedEphemeralPolicy &&
                            (_selected as TimedEphemeralPolicy).seconds ==
                                seconds,
                        onTap: () => _select(TimedEphemeralPolicy(seconds)),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    FilledButton(
                      key: const Key('ephemeral-policy-confirm'),
                      onPressed: () => widget.onConfirm(_selected),
                      child: Text(
                        _selected is ViewOnceEphemeralPolicy
                            ? 'Отправить для одного просмотра'
                            : 'Отправить с таймером',
                      ),
                    ),
                    TextButton(
                      key: const Key('ephemeral-policy-cancel'),
                      onPressed: widget.onCancel,
                      child: const Text('Отмена'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PolicyTile extends StatelessWidget {
  const _PolicyTile({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(title),
      trailing: selected
          ? Icon(
              Icons.check_circle,
              color: Theme.of(context).colorScheme.primary,
            )
          : const Icon(Icons.circle_outlined),
      selected: selected,
      onTap: onTap,
    ),
  );
}

List<int> _validatedSeconds(List<int> values) {
  if (values.isEmpty) {
    throw ArgumentError.value(values, 'availableSeconds', 'Cannot be empty');
  }
  final normalized = values.toSet().toList()..sort();
  if (normalized.any((value) => value <= 0 || value > 3600)) {
    throw ArgumentError.value(
      values,
      'availableSeconds',
      'Values must be in 1...3600',
    );
  }
  return List<int>.unmodifiable(normalized);
}

String _durationLabel(int seconds) {
  if (seconds < 60) return '$seconds с';
  if (seconds == 60) return '1 минута';
  return '${seconds ~/ 60} мин';
}
