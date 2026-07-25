import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';

class PollAttachmentModule extends AttachmentModuleController {
  PollAttachmentModule({required super.dependencies})
    : questionController = TextEditingController(),
      explanationController = TextEditingController() {
    questionController.addListener(_handleTextChanged);
    explanationController.addListener(_handleTextChanged);
    _addOption(notify: false);
    _addOption(notify: false);
  }

  final TextEditingController questionController;
  final TextEditingController explanationController;
  final List<_PollOptionController> _options = <_PollOptionController>[];
  late final String _preparedId = dependencies.createId();
  bool anonymous = true;
  bool multipleAnswers = false;
  bool quizMode = false;
  int? correctOptionIndex;

  @override
  AttachmentCategory get category => AttachmentCategory.poll;

  @override
  String get title => 'Poll';

  @override
  IconData get icon => CupertinoIcons.chart_bar;

  List<TextEditingController> get optionControllers =>
      _options.map((option) => option.controller).toList(growable: false);

  List<String> get _validOptions => _options
      .map((option) => option.controller.text.trim())
      .where((text) => text.isNotEmpty)
      .toList(growable: false);

  @override
  bool get canSend =>
      questionController.text.trim().isNotEmpty && _validOptions.length >= 2;

  @override
  bool get isLoading => false;

  @override
  List<PreparedAttachment> get preparedAttachments {
    if (!canSend) return const <PreparedAttachment>[];
    final options = _validOptions;
    final correctIndex = quizMode && correctOptionIndex != null
        ? correctOptionIndex!.clamp(0, options.length - 1)
        : null;
    return <PreparedAttachment>[
      PreparedAttachment(
        id: _preparedId,
        category: category,
        preview: AttachmentPreview(
          kind: AttachmentPreviewKind.poll,
          title: questionController.text.trim(),
          subtitle: '${options.length} options',
          data: <String, Object?>{'options': options.take(3).toList()},
        ),
        metadata: AttachmentMetadata(<String, Object?>{
          'anonymous': anonymous,
          'multipleAnswers': multipleAnswers,
          'quizMode': quizMode,
        }),
        sendPayload: AttachmentSendPayload(
          type: 'poll',
          data: <String, Object?>{
            'question': questionController.text.trim(),
            'options': options,
            'anonymous': anonymous,
            'multiple_answers': multipleAnswers,
            'quiz_mode': quizMode,
            'correct_option_index': ?correctIndex,
            if (explanationController.text.trim().isNotEmpty)
              'explanation': explanationController.text.trim(),
          },
        ),
      ),
    ];
  }

  @override
  Future<void> load() async {}

  void addOption() {
    if (_options.length >= 10) return;
    _addOption();
  }

  void _addOption({bool notify = true, String text = ''}) {
    final option = _PollOptionController(
      id: dependencies.createId(),
      controller: TextEditingController(text: text),
    );
    option.controller.addListener(_handleTextChanged);
    _options.add(option);
    if (notify) notifyModuleChanged();
  }

  void removeOption(int index) {
    if (_options.length <= 2 || index < 0 || index >= _options.length) return;
    final removed = _options.removeAt(index);
    removed.controller
      ..removeListener(_handleTextChanged)
      ..dispose();
    if (correctOptionIndex == index) {
      correctOptionIndex = null;
    } else if (correctOptionIndex != null && correctOptionIndex! > index) {
      correctOptionIndex = correctOptionIndex! - 1;
    }
    notifyModuleChanged();
  }

  void moveOption(int from, int to) {
    if (from < 0 ||
        from >= _options.length ||
        to < 0 ||
        to >= _options.length) {
      return;
    }
    final item = _options.removeAt(from);
    _options.insert(to, item);
    final correct = correctOptionIndex;
    if (correct == from) {
      correctOptionIndex = to;
    } else if (correct != null && from < correct && to >= correct) {
      correctOptionIndex = correct - 1;
    } else if (correct != null && from > correct && to <= correct) {
      correctOptionIndex = correct + 1;
    }
    notifyModuleChanged();
  }

  void setAnonymous(bool value) {
    anonymous = value;
    notifyModuleChanged();
  }

  void setMultipleAnswers(bool value) {
    multipleAnswers = value;
    notifyModuleChanged();
  }

  void setQuizMode(bool value) {
    quizMode = value;
    if (!value) correctOptionIndex = null;
    notifyModuleChanged();
  }

  void setCorrectOption(int? index) {
    correctOptionIndex = index;
    notifyModuleChanged();
  }

  void _handleTextChanged() => notifyModuleChanged();

  @override
  Future<void> clearDraft() async {
    questionController.clear();
    explanationController.clear();
    anonymous = true;
    multipleAnswers = false;
    quizMode = false;
    correctOptionIndex = null;
    _replaceOptions(const <String>['', '']);
    notifyModuleChanged();
  }

  @override
  Map<String, Object?> exportDraft() => <String, Object?>{
    if (questionController.text.isNotEmpty) 'question': questionController.text,
    'options': _options.map((option) => option.controller.text).toList(),
    'anonymous': anonymous,
    'multipleAnswers': multipleAnswers,
    'quizMode': quizMode,
    if (correctOptionIndex != null) 'correctOptionIndex': correctOptionIndex,
    if (explanationController.text.isNotEmpty)
      'explanation': explanationController.text,
  };

  @override
  Future<void> restoreDraft(Map<String, Object?>? draft) async {
    questionController.text = draft?['question']?.toString() ?? '';
    explanationController.text = draft?['explanation']?.toString() ?? '';
    anonymous = draft?['anonymous'] as bool? ?? true;
    multipleAnswers = draft?['multipleAnswers'] as bool? ?? false;
    quizMode = draft?['quizMode'] as bool? ?? false;
    correctOptionIndex = (draft?['correctOptionIndex'] as num?)?.toInt();
    final rawOptions = draft?['options'];
    final options = rawOptions is List
        ? rawOptions.map((value) => value.toString()).toList(growable: false)
        : const <String>[];
    _replaceOptions(options.length >= 2 ? options : const <String>['', '']);
    notifyModuleChanged();
  }

  void _replaceOptions(List<String> options) {
    for (final option in _options) {
      option.controller
        ..removeListener(_handleTextChanged)
        ..dispose();
    }
    _options.clear();
    for (final text in options.take(10)) {
      _addOption(notify: false, text: text);
    }
  }

  @override
  Widget buildView(
    BuildContext context,
    AttachmentModuleViewContext viewContext,
  ) {
    return PollAttachmentModuleView(module: this, viewContext: viewContext);
  }

  @override
  void dispose() {
    questionController
      ..removeListener(_handleTextChanged)
      ..dispose();
    explanationController
      ..removeListener(_handleTextChanged)
      ..dispose();
    for (final option in _options) {
      option.controller
        ..removeListener(_handleTextChanged)
        ..dispose();
    }
    super.dispose();
  }
}

class PollAttachmentModuleView extends StatelessWidget {
  const PollAttachmentModuleView({
    super.key,
    required this.module,
    required this.viewContext,
  });

  final PollAttachmentModule module;
  final AttachmentModuleViewContext viewContext;

  @override
  Widget build(BuildContext context) {
    final isRussian = viewContext.isRussian;
    return AnimatedBuilder(
      animation: module,
      builder: (context, _) {
        final controllers = module.optionControllers;
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 110),
          children: [
            _FormField(
              controller: module.questionController,
              label: isRussian ? 'Вопрос' : 'Question',
              hint: isRussian ? 'Задайте вопрос' : 'Ask a question',
              maxLines: 3,
              textInputAction: TextInputAction.next,
              key: const ValueKey<String>('poll-question'),
            ),
            const SizedBox(height: 12),
            Text(
              isRussian ? 'Варианты' : 'Options',
              style: const TextStyle(
                color: NexusGlassTokens.secondaryText,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 7),
            for (var index = 0; index < controllers.length; index++) ...[
              AnimatedSize(
                duration: const Duration(milliseconds: 190),
                child: Row(
                  key: ValueKey<String>('poll-option-$index'),
                  children: [
                    if (module.quizMode)
                      IconButton(
                        tooltip: isRussian
                            ? 'Правильный вариант'
                            : 'Correct option',
                        onPressed: () => module.setCorrectOption(index),
                        icon: Icon(
                          module.correctOptionIndex == index
                              ? CupertinoIcons.checkmark_circle_fill
                              : CupertinoIcons.circle,
                          color: module.correctOptionIndex == index
                              ? NexusGlassTokens.success
                              : NexusGlassTokens.secondaryText,
                        ),
                      ),
                    Expanded(
                      child: _FormField(
                        controller: controllers[index],
                        label:
                            '${isRussian ? 'Вариант' : 'Option'} ${index + 1}',
                        hint: isRussian ? 'Введите вариант' : 'Enter an option',
                        textInputAction: index == controllers.length - 1
                            ? TextInputAction.done
                            : TextInputAction.next,
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: isRussian ? 'Выше' : 'Move up',
                          onPressed: index == 0
                              ? null
                              : () => module.moveOption(index, index - 1),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(CupertinoIcons.chevron_up, size: 16),
                        ),
                        IconButton(
                          tooltip: isRussian ? 'Удалить' : 'Delete',
                          onPressed: controllers.length <= 2
                              ? null
                              : () => module.removeOption(index),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            CupertinoIcons.minus_circle,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: controllers.length >= 10 ? null : module.addOption,
                icon: const Icon(CupertinoIcons.add_circled),
                label: Text(isRussian ? 'Добавить вариант' : 'Add option'),
              ),
            ),
            const SizedBox(height: 5),
            _PollSwitch(
              title: isRussian ? 'Анонимный опрос' : 'Anonymous poll',
              value: module.anonymous,
              onChanged: module.setAnonymous,
            ),
            _PollSwitch(
              title: isRussian ? 'Несколько ответов' : 'Multiple answers',
              value: module.multipleAnswers,
              onChanged: module.setMultipleAnswers,
            ),
            _PollSwitch(
              title: isRussian ? 'Режим викторины' : 'Quiz mode',
              value: module.quizMode,
              onChanged: module.setQuizMode,
            ),
            if (module.quizMode) ...[
              const SizedBox(height: 9),
              _FormField(
                controller: module.explanationController,
                label: isRussian ? 'Пояснение' : 'Explanation',
                hint: isRussian
                    ? 'Показывается после ответа'
                    : 'Shown after an answer',
                maxLines: 3,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _FormField extends StatelessWidget {
  const _FormField({
    super.key,
    required this.controller,
    required this.label,
    required this.hint,
    this.maxLines = 1,
    this.textInputAction,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final int maxLines;
  final TextInputAction? textInputAction;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      textInputAction: textInputAction,
      style: const TextStyle(color: NexusGlassTokens.primaryText),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: NexusGlassTokens.groupedSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

class _PollSwitch extends StatelessWidget {
  const _PollSwitch({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: Text(
        title,
        style: const TextStyle(color: NexusGlassTokens.primaryText),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _PollOptionController {
  const _PollOptionController({required this.id, required this.controller});

  final String id;
  final TextEditingController controller;
}
