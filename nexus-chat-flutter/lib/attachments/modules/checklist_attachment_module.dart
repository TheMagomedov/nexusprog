import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';

class ChecklistAttachmentModule extends AttachmentModuleController {
  ChecklistAttachmentModule({required super.dependencies})
    : titleController = TextEditingController() {
    titleController.addListener(_handleTextChanged);
    _addItem(notify: false);
    _addItem(notify: false);
  }

  final TextEditingController titleController;
  final List<_ChecklistItemController> _items = <_ChecklistItemController>[];
  late final String _preparedId = dependencies.createId();
  bool participantsCanAdd = true;
  DateTime? dueDate;

  @override
  AttachmentCategory get category => AttachmentCategory.checklist;

  @override
  String get title => 'Checklist';

  @override
  IconData get icon => CupertinoIcons.checkmark_square;

  List<TextEditingController> get itemControllers =>
      _items.map((item) => item.controller).toList(growable: false);

  List<String> get _validItems => _items
      .map((item) => item.controller.text.trim())
      .where((text) => text.isNotEmpty)
      .toList(growable: false);

  @override
  bool get canSend =>
      titleController.text.trim().isNotEmpty && _validItems.isNotEmpty;

  @override
  List<PreparedAttachment> get preparedAttachments {
    if (!canSend) return const <PreparedAttachment>[];
    final items = _validItems;
    return <PreparedAttachment>[
      PreparedAttachment(
        id: _preparedId,
        category: category,
        preview: AttachmentPreview(
          kind: AttachmentPreviewKind.checklist,
          title: titleController.text.trim(),
          subtitle: '${items.length} tasks',
          data: <String, Object?>{'items': items.take(3).toList()},
        ),
        metadata: AttachmentMetadata(<String, Object?>{
          'participantsCanAdd': participantsCanAdd,
          if (dueDate != null) 'dueDate': dueDate!.toIso8601String(),
        }),
        sendPayload: AttachmentSendPayload(
          type: 'checklist',
          data: <String, Object?>{
            'title': titleController.text.trim(),
            'items': [
              for (final item in items)
                <String, Object?>{'text': item, 'completed': false},
            ],
            'participants_can_add': participantsCanAdd,
            if (dueDate != null) 'due_at': dueDate!.toUtc().toIso8601String(),
          },
        ),
      ),
    ];
  }

  @override
  Future<void> load() async {}

  void addItem() {
    if (_items.length >= 50) return;
    _addItem();
  }

  void _addItem({bool notify = true, String text = ''}) {
    final item = _ChecklistItemController(
      id: dependencies.createId(),
      controller: TextEditingController(text: text),
    );
    item.controller.addListener(_handleTextChanged);
    _items.add(item);
    if (notify) notifyModuleChanged();
  }

  void removeItem(int index) {
    if (_items.length <= 1 || index < 0 || index >= _items.length) return;
    final removed = _items.removeAt(index);
    removed.controller
      ..removeListener(_handleTextChanged)
      ..dispose();
    notifyModuleChanged();
  }

  void moveItem(int from, int to) {
    if (from < 0 || from >= _items.length || to < 0 || to >= _items.length) {
      return;
    }
    final item = _items.removeAt(from);
    _items.insert(to, item);
    notifyModuleChanged();
  }

  void setParticipantsCanAdd(bool value) {
    participantsCanAdd = value;
    notifyModuleChanged();
  }

  void setDueDate(DateTime? value) {
    dueDate = value;
    notifyModuleChanged();
  }

  void _handleTextChanged() => notifyModuleChanged();

  @override
  Future<void> clearDraft() async {
    titleController.clear();
    participantsCanAdd = true;
    dueDate = null;
    _replaceItems(const <String>['', '']);
    notifyModuleChanged();
  }

  @override
  Map<String, Object?> exportDraft() => <String, Object?>{
    if (titleController.text.isNotEmpty) 'title': titleController.text,
    'items': _items.map((item) => item.controller.text).toList(),
    'participantsCanAdd': participantsCanAdd,
    if (dueDate != null) 'dueDate': dueDate!.toIso8601String(),
  };

  @override
  Future<void> restoreDraft(Map<String, Object?>? draft) async {
    titleController.text = draft?['title']?.toString() ?? '';
    participantsCanAdd = draft?['participantsCanAdd'] as bool? ?? true;
    dueDate = DateTime.tryParse(draft?['dueDate']?.toString() ?? '');
    final rawItems = draft?['items'];
    final items = rawItems is List
        ? rawItems.map((value) => value.toString()).toList(growable: false)
        : const <String>[];
    _replaceItems(items.isNotEmpty ? items : const <String>['', '']);
    notifyModuleChanged();
  }

  void _replaceItems(List<String> items) {
    for (final item in _items) {
      item.controller
        ..removeListener(_handleTextChanged)
        ..dispose();
    }
    _items.clear();
    for (final text in items.take(50)) {
      _addItem(notify: false, text: text);
    }
  }

  @override
  Widget buildView(
    BuildContext context,
    AttachmentModuleViewContext viewContext,
  ) {
    return ChecklistAttachmentModuleView(
      module: this,
      viewContext: viewContext,
    );
  }

  @override
  void dispose() {
    titleController
      ..removeListener(_handleTextChanged)
      ..dispose();
    for (final item in _items) {
      item.controller
        ..removeListener(_handleTextChanged)
        ..dispose();
    }
    super.dispose();
  }
}

class ChecklistAttachmentModuleView extends StatelessWidget {
  const ChecklistAttachmentModuleView({
    super.key,
    required this.module,
    required this.viewContext,
  });

  final ChecklistAttachmentModule module;
  final AttachmentModuleViewContext viewContext;

  @override
  Widget build(BuildContext context) {
    final isRussian = viewContext.isRussian;
    return AnimatedBuilder(
      animation: module,
      builder: (context, _) {
        final controllers = module.itemControllers;
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 110),
          children: [
            TextField(
              key: const ValueKey<String>('checklist-title'),
              controller: module.titleController,
              maxLines: 2,
              textInputAction: TextInputAction.next,
              style: const TextStyle(color: NexusGlassTokens.primaryText),
              decoration: InputDecoration(
                labelText: isRussian ? 'Название' : 'Title',
                hintText: isRussian ? 'Новый чек-лист' : 'New checklist',
                filled: true,
                fillColor: NexusGlassTokens.groupedSurface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              isRussian ? 'Задачи' : 'Tasks',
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
                  key: ValueKey<String>('checklist-item-$index'),
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(right: 9),
                      child: Icon(
                        CupertinoIcons.square,
                        color: NexusGlassTokens.secondaryText,
                        size: 21,
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: controllers[index],
                        textInputAction: index == controllers.length - 1
                            ? TextInputAction.done
                            : TextInputAction.next,
                        style: const TextStyle(
                          color: NexusGlassTokens.primaryText,
                        ),
                        decoration: InputDecoration(
                          hintText:
                              '${isRussian ? 'Пункт' : 'Task'} ${index + 1}',
                          filled: true,
                          fillColor: NexusGlassTokens.groupedSurface,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(15),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: isRussian ? 'Выше' : 'Move up',
                          onPressed: index == 0
                              ? null
                              : () => module.moveItem(index, index - 1),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(CupertinoIcons.chevron_up, size: 16),
                        ),
                        IconButton(
                          tooltip: isRussian ? 'Удалить' : 'Delete',
                          onPressed: controllers.length <= 1
                              ? null
                              : () => module.removeItem(index),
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
                onPressed: controllers.length >= 50 ? null : module.addItem,
                icon: const Icon(CupertinoIcons.add_circled),
                label: Text(isRussian ? 'Добавить пункт' : 'Add task'),
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(
                isRussian
                    ? 'Участники могут добавлять пункты'
                    : 'Participants can add tasks',
                style: const TextStyle(color: NexusGlassTokens.primaryText),
              ),
              value: module.participantsCanAdd,
              onChanged: module.setParticipantsCanAdd,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(CupertinoIcons.calendar),
              title: Text(
                module.dueDate == null
                    ? (isRussian ? 'Срок не задан' : 'No due date')
                    : MaterialLocalizations.of(
                        context,
                      ).formatMediumDate(module.dueDate!),
                style: const TextStyle(color: NexusGlassTokens.primaryText),
              ),
              trailing: module.dueDate == null
                  ? const Icon(CupertinoIcons.chevron_forward)
                  : IconButton(
                      tooltip: isRussian ? 'Убрать срок' : 'Clear due date',
                      onPressed: () => module.setDueDate(null),
                      icon: const Icon(CupertinoIcons.xmark_circle_fill),
                    ),
              onTap: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                  context: context,
                  initialDate: module.dueDate ?? now,
                  firstDate: DateTime(now.year, now.month, now.day),
                  lastDate: DateTime(now.year + 10),
                );
                if (picked != null) module.setDueDate(picked);
              },
            ),
          ],
        );
      },
    );
  }
}

class _ChecklistItemController {
  const _ChecklistItemController({required this.id, required this.controller});

  final String id;
  final TextEditingController controller;
}
