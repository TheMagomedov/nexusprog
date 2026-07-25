import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../domain/composer_document.dart';
import '../domain/message_reference.dart';
import 'nexus_reply_panel.dart';

const richReplyComposerKey = ValueKey<String>('rich-reply-composer');
const richReplyActiveTextFieldKey = ValueKey<String>(
  'rich-reply-active-text-field',
);
const richReplySendButtonKey = ValueKey<String>('rich-reply-send-button');

class RichReplyComposerController extends ChangeNotifier {
  RichReplyComposerController({
    ComposerDocument? document,
    TextEditingController? textEditingController,
    FocusNode? focusNode,
  }) : textController = textEditingController ?? TextEditingController(),
       focusNode = focusNode ?? FocusNode(debugLabel: 'rich-reply-composer'),
       _ownsTextController = textEditingController == null,
       _ownsFocusNode = focusNode == null {
    _replaceEntries(
      document ?? ComposerDocument.plain(textController.text),
      notify: false,
    );
    textController.addListener(_handleActiveTextChanged);
  }

  final TextEditingController textController;
  final FocusNode focusNode;
  final bool _ownsTextController;
  final bool _ownsFocusNode;
  final List<_ComposerEntry> _entries = <_ComposerEntry>[];
  int _nextToken = 0;
  String? _activeTextToken;
  bool _synchronizingText = false;

  List<ComposerBlock> get blocks =>
      List<ComposerBlock>.unmodifiable(_entries.map((entry) => entry.block));

  int? get activeTextBlockIndex {
    final token = _activeTextToken;
    if (token == null) return null;
    final index = _entries.indexWhere((entry) => entry.token == token);
    return index < 0 ? null : index;
  }

  String blockTokenAt(int index) {
    RangeError.checkValidIndex(index, _entries, 'index');
    return _entries[index].token;
  }

  ComposerDocument buildDocument({bool dropEmptyTextBlocks = true}) {
    final result = _entries
        .map((entry) => entry.block)
        .where(
          (block) =>
              !dropEmptyTextBlocks ||
              block is! ComposerTextBlock ||
              !block.isEmpty,
        )
        .toList(growable: false);
    return ComposerDocument(blocks: result);
  }

  void replaceDocument(ComposerDocument document) {
    _replaceEntries(document, notify: true);
  }

  int insertQuote(MessageReference reference, {int? index}) {
    final target = index ?? activeTextBlockIndex ?? _entries.length;
    RangeError.checkValueInInterval(target, 0, _entries.length, 'index');
    _entries.insert(
      target,
      _ComposerEntry(
        token: _newToken(),
        block: ComposerQuoteBlock(reference: reference),
      ),
    );
    notifyListeners();
    return target;
  }

  int insertTextBlock(String text, {int? index, bool activate = false}) {
    final target = index ?? _entries.length;
    RangeError.checkValueInInterval(target, 0, _entries.length, 'index');
    final entry = _ComposerEntry(
      token: _newToken(),
      block: ComposerTextBlock.plain(text),
    );
    _entries.insert(target, entry);
    if (activate) {
      _activeTextToken = entry.token;
      _synchronizeController(text, requestFocus: true);
    }
    notifyListeners();
    return target;
  }

  void setTextBlockText(int index, String text, {bool activate = false}) {
    RangeError.checkValidIndex(index, _entries, 'index');
    final entry = _entries[index];
    if (entry.block is! ComposerTextBlock) {
      throw ArgumentError.value(index, 'index', 'Block is not text');
    }
    entry.block = ComposerTextBlock.plain(text);
    if (activate || entry.token == _activeTextToken) {
      _activeTextToken = entry.token;
      _synchronizeController(text, requestFocus: activate);
    }
    notifyListeners();
  }

  void activateTextBlock(int index, {bool requestFocus = true}) {
    RangeError.checkValidIndex(index, _entries, 'index');
    final entry = _entries[index];
    final block = entry.block;
    if (block is! ComposerTextBlock) {
      throw ArgumentError.value(index, 'index', 'Block is not text');
    }
    _activeTextToken = entry.token;
    _synchronizeController(block.text.plainText, requestFocus: requestFocus);
    notifyListeners();
  }

  void removeBlock(int index) {
    RangeError.checkValidIndex(index, _entries, 'index');
    final removed = _entries.removeAt(index);
    if (removed.token == _activeTextToken) {
      _activeTextToken = null;
      _selectNearestTextBlock(index);
    }
    _ensureTextBlock();
    notifyListeners();
  }

  void removeQuoteByReferenceId(String referenceId) {
    final index = _entries.indexWhere(
      (entry) =>
          entry.block is ComposerQuoteBlock &&
          (entry.block as ComposerQuoteBlock).reference.id == referenceId,
    );
    if (index >= 0) removeBlock(index);
  }

  void moveBlock(int oldIndex, int newIndex) {
    RangeError.checkValidIndex(oldIndex, _entries, 'oldIndex');
    RangeError.checkValidIndex(newIndex, _entries, 'newIndex');
    if (newIndex == oldIndex) return;
    final entry = _entries.removeAt(oldIndex);
    _entries.insert(newIndex, entry);
    notifyListeners();
  }

  void _replaceEntries(ComposerDocument document, {required bool notify}) {
    _entries
      ..clear()
      ..addAll(
        document.blocks.map(
          (block) => _ComposerEntry(token: _newToken(), block: block),
        ),
      );
    _activeTextToken = null;
    _ensureTextBlock();
    final activeIndex = _entries.lastIndexWhere(
      (entry) => entry.block is ComposerTextBlock,
    );
    final activeEntry = _entries[activeIndex];
    _activeTextToken = activeEntry.token;
    _synchronizeController(
      (activeEntry.block as ComposerTextBlock).text.plainText,
      requestFocus: false,
    );
    if (notify) notifyListeners();
  }

  void _ensureTextBlock() {
    if (_entries.any((entry) => entry.block is ComposerTextBlock)) return;
    final entry = _ComposerEntry(
      token: _newToken(),
      block: ComposerTextBlock.plain(''),
    );
    _entries.add(entry);
    _activeTextToken = entry.token;
    _synchronizeController('', requestFocus: false);
  }

  void _selectNearestTextBlock(int removedIndex) {
    if (_entries.isEmpty) return;
    for (var distance = 0; distance < _entries.length; distance++) {
      final before = removedIndex - 1 - distance;
      if (before >= 0 && _entries[before].block is ComposerTextBlock) {
        final entry = _entries[before];
        _activeTextToken = entry.token;
        _synchronizeController(
          (entry.block as ComposerTextBlock).text.plainText,
          requestFocus: false,
        );
        return;
      }
      final after = removedIndex + distance;
      if (after < _entries.length &&
          _entries[after].block is ComposerTextBlock) {
        final entry = _entries[after];
        _activeTextToken = entry.token;
        _synchronizeController(
          (entry.block as ComposerTextBlock).text.plainText,
          requestFocus: false,
        );
        return;
      }
    }
  }

  void _synchronizeController(String text, {required bool requestFocus}) {
    _synchronizingText = true;
    textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _synchronizingText = false;
    if (requestFocus) focusNode.requestFocus();
  }

  void _handleActiveTextChanged() {
    if (_synchronizingText) return;
    final index = activeTextBlockIndex;
    if (index == null) return;
    _entries[index].block = ComposerTextBlock.plain(textController.text);
    notifyListeners();
  }

  String _newToken() => 'reply-block-${_nextToken++}';

  @override
  void dispose() {
    textController.removeListener(_handleActiveTextChanged);
    if (_ownsTextController) textController.dispose();
    if (_ownsFocusNode) focusNode.dispose();
    super.dispose();
  }
}

class _ComposerEntry {
  _ComposerEntry({required this.token, required this.block});

  final String token;
  ComposerBlock block;
}

class RichReplyComposer extends StatelessWidget {
  const RichReplyComposer({
    super.key,
    required this.controller,
    this.onSend,
    this.placeholder = 'Message',
    this.sendTooltip = 'Send',
    this.removeQuoteTooltip = 'Remove quote',
    this.activateTextBlockLabel = 'Edit text block',
    this.messageFallbackLabel = 'Message',
    this.maxHeight = 320,
    this.autofocus = false,
  });

  final RichReplyComposerController controller;
  final ValueChanged<ComposerDocument>? onSend;
  final String placeholder;
  final String sendTooltip;
  final String removeQuoteTooltip;
  final String activateTextBlockLabel;
  final String messageFallbackLabel;
  final double maxHeight;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final blocks = controller.blocks;
        return NexusReplyGlassSurface(
          key: richReplyComposerKey,
          borderRadius: BorderRadius.circular(20),
          padding: const EdgeInsets.fromLTRB(8, 8, 6, 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: ReorderableListView.builder(
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    physics: const ClampingScrollPhysics(),
                    itemCount: blocks.length,
                    onReorderItem: controller.moveBlock,
                    itemBuilder: (context, index) {
                      final block = blocks[index];
                      final token = controller.blockTokenAt(index);
                      return Padding(
                        key: ValueKey<String>(token),
                        padding: const EdgeInsets.only(bottom: 5),
                        child: block is ComposerQuoteBlock
                            ? ComposerQuoteBlockView(
                                block: block,
                                dragIndex: index,
                                removeTooltip: removeQuoteTooltip,
                                messageFallbackLabel: messageFallbackLabel,
                                onRemove: () => controller.removeBlock(index),
                              )
                            : _ComposerTextBlockView(
                                block: block as ComposerTextBlock,
                                active:
                                    controller.activeTextBlockIndex == index,
                                controller: controller,
                                index: index,
                                placeholder: placeholder,
                                activateLabel: activateTextBlockLabel,
                                autofocus: autofocus,
                              ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 5),
              IconButton.filled(
                key: richReplySendButtonKey,
                onPressed: onSend == null
                    ? null
                    : () => onSend!(controller.buildDocument()),
                tooltip: sendTooltip,
                icon: const Icon(CupertinoIcons.arrow_up, size: 19),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ComposerTextBlockView extends StatelessWidget {
  const _ComposerTextBlockView({
    required this.block,
    required this.active,
    required this.controller,
    required this.index,
    required this.placeholder,
    required this.activateLabel,
    required this.autofocus,
  });

  final ComposerTextBlock block;
  final bool active;
  final RichReplyComposerController controller;
  final int index;
  final String placeholder;
  final String activateLabel;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    if (active) {
      return TextField(
        key: richReplyActiveTextFieldKey,
        controller: controller.textController,
        focusNode: controller.focusNode,
        autofocus: autofocus,
        minLines: 1,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          hintText: placeholder,
          isDense: true,
          filled: false,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 7,
          ),
        ),
      );
    }
    final text = block.text.plainText;
    return Semantics(
      button: true,
      label: activateLabel,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => controller.activateTextBlock(index),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                text.isEmpty ? placeholder : text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: text.isEmpty
                      ? Theme.of(context).hintColor
                      : Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ComposerQuoteBlockView extends StatelessWidget {
  const ComposerQuoteBlockView({
    super.key,
    required this.block,
    required this.dragIndex,
    required this.onRemove,
    required this.removeTooltip,
    required this.messageFallbackLabel,
  });

  final ComposerQuoteBlock block;
  final int dragIndex;
  final VoidCallback onRemove;
  final String removeTooltip;
  final String messageFallbackLabel;

  @override
  Widget build(BuildContext context) {
    final reference = block.reference;
    final accent = Theme.of(context).colorScheme.primary;
    final fragment = reference.quote?.plainTextSnapshot ?? messageFallbackLabel;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 5, 2, 5),
        child: Row(
          children: <Widget>[
            Container(
              width: 3,
              height: 34,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    reference.isCrossChat &&
                            reference.sourceChatTitleSnapshot.isNotEmpty
                        ? '${reference.sourceChatTitleSnapshot} · ${reference.sourceAuthorNameSnapshot}'
                        : reference.sourceAuthorNameSnapshot,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    fragment,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onRemove,
              tooltip: removeTooltip,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              icon: const Icon(CupertinoIcons.xmark, size: 15),
            ),
            ReorderableDragStartListener(
              index: dragIndex,
              child: const SizedBox(
                width: 34,
                height: 34,
                child: Icon(CupertinoIcons.line_horizontal_3, size: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
