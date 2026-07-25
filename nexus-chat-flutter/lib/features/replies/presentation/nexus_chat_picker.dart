import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

const nexusChatPickerSearchKey = ValueKey<String>('nexus-chat-picker-search');
const nexusChatPickerListKey = ValueKey<String>('nexus-chat-picker-list');

class NexusChatPickerEntry<T> {
  const NexusChatPickerEntry({
    required this.id,
    required this.value,
    required this.title,
    this.subtitle,
    this.section,
    this.avatar,
    this.searchTerms = const <String>[],
    this.hasAccess = true,
    this.canWrite = true,
    this.isBlocked = false,
    this.allowsCrossChatReferences = true,
    this.disabledReason,
  });

  final String id;
  final T value;
  final String title;
  final String? subtitle;
  final String? section;
  final ImageProvider? avatar;
  final List<String> searchTerms;
  final bool hasAccess;
  final bool canWrite;
  final bool isBlocked;
  final bool allowsCrossChatReferences;
  final String? disabledReason;

  bool get isSelectable =>
      hasAccess && canWrite && !isBlocked && allowsCrossChatReferences;

  String get searchableText =>
      <String>[title, ?subtitle, ?section, ...searchTerms].join(' ');
}

typedef NexusChatPickerFilter<T> = bool Function(NexusChatPickerEntry<T> item);
typedef NexusChatPickerItemBuilder<T> =
    Widget Function(
      BuildContext context,
      NexusChatPickerEntry<T> item,
      bool enabled,
      VoidCallback? onTap,
    );

class NexusChatPicker<T> extends StatefulWidget {
  const NexusChatPicker({
    super.key,
    required this.items,
    required this.onSelected,
    this.filter,
    this.itemBuilder,
    this.searchController,
    this.searchHint = 'Search chats',
    this.emptyLabel = 'No chats found',
    this.debounce = const Duration(milliseconds: 220),
    this.showUnavailable = false,
    this.onQueryChanged,
    this.padding = const EdgeInsets.fromLTRB(12, 10, 12, 12),
  });

  final List<NexusChatPickerEntry<T>> items;
  final ValueChanged<T> onSelected;
  final NexusChatPickerFilter<T>? filter;
  final NexusChatPickerItemBuilder<T>? itemBuilder;
  final TextEditingController? searchController;
  final String searchHint;
  final String emptyLabel;
  final Duration debounce;
  final bool showUnavailable;
  final ValueChanged<String>? onQueryChanged;
  final EdgeInsetsGeometry padding;

  @override
  State<NexusChatPicker<T>> createState() => _NexusChatPickerState<T>();
}

class _NexusChatPickerState<T> extends State<NexusChatPicker<T>> {
  late TextEditingController _searchController;
  late bool _ownsSearchController;
  String _lastObservedQuery = '';
  Timer? _debounceTimer;
  List<NexusChatPickerEntry<T>> _visible = <NexusChatPickerEntry<T>>[];

  @override
  void initState() {
    super.initState();
    _ownsSearchController = widget.searchController == null;
    _searchController = widget.searchController ?? TextEditingController();
    _lastObservedQuery = _searchController.text;
    _searchController.addListener(_handleSearchControllerChanged);
    _visible = _filterItems(_searchController.text);
  }

  @override
  void didUpdateWidget(covariant NexusChatPicker<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchController != widget.searchController) {
      _debounceTimer?.cancel();
      _searchController.removeListener(_handleSearchControllerChanged);
      if (_ownsSearchController) _searchController.dispose();
      _ownsSearchController = widget.searchController == null;
      _searchController = widget.searchController ?? TextEditingController();
      _lastObservedQuery = _searchController.text;
      _searchController.addListener(_handleSearchControllerChanged);
      _visible = _filterItems(_searchController.text);
    }
    if (oldWidget.items != widget.items ||
        oldWidget.filter != widget.filter ||
        oldWidget.showUnavailable != widget.showUnavailable) {
      _visible = _filterItems(_searchController.text);
    }
  }

  void _handleSearchControllerChanged() {
    final query = _searchController.text;
    if (query == _lastObservedQuery) return;
    _lastObservedQuery = query;
    _scheduleSearch(query);
  }

  void _scheduleSearch(String query) {
    _debounceTimer?.cancel();
    widget.onQueryChanged?.call(query);
    _debounceTimer = Timer(widget.debounce, () {
      if (!mounted) return;
      setState(() => _visible = _filterItems(query));
    });
  }

  List<NexusChatPickerEntry<T>> _filterItems(String query) {
    final tokens = _normalize(
      query,
    ).split(' ').where((token) => token.isNotEmpty).toList(growable: false);
    return widget.items
        .where((item) {
          if (!widget.showUnavailable && !item.isSelectable) return false;
          if (widget.filter != null && !widget.filter!(item)) return false;
          if (tokens.isEmpty) return true;
          final haystack = _normalize(item.searchableText);
          return tokens.every(haystack.contains);
        })
        .toList(growable: false);
  }

  String _normalize(String value) => value
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll('@', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.removeListener(_handleSearchControllerChanged);
    if (_ownsSearchController) _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: widget.padding,
      child: Column(
        children: <Widget>[
          TextField(
            key: nexusChatPickerSearchKey,
            controller: _searchController,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: widget.searchHint,
              prefixIcon: const Icon(CupertinoIcons.search, size: 19),
              isDense: true,
              filled: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(15),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _visible.isEmpty
                ? Center(child: Text(widget.emptyLabel))
                : ListView.builder(
                    key: nexusChatPickerListKey,
                    itemCount: _visible.length,
                    itemBuilder: (context, index) {
                      final item = _visible[index];
                      final enabled = item.isSelectable;
                      final onTap = enabled
                          ? () => widget.onSelected(item.value)
                          : null;
                      return widget.itemBuilder?.call(
                            context,
                            item,
                            enabled,
                            onTap,
                          ) ??
                          _DefaultChatPickerTile<T>(
                            item: item,
                            enabled: enabled,
                            onTap: onTap,
                          );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _DefaultChatPickerTile<T> extends StatelessWidget {
  const _DefaultChatPickerTile({
    required this.item,
    required this.enabled,
    required this.onTap,
  });

  final NexusChatPickerEntry<T> item;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = enabled
        ? item.subtitle
        : item.disabledReason ?? item.subtitle;
    return Semantics(
      button: true,
      enabled: enabled,
      label: <String>[item.title, ?subtitle].join(', '),
      child: ListTile(
        enabled: enabled,
        onTap: onTap,
        leading: CircleAvatar(
          foregroundImage: item.avatar,
          child: item.avatar == null
              ? Text(
                  item.title.trim().isEmpty
                      ? '?'
                      : item.title.trim().characters.first.toUpperCase(),
                )
              : null,
        ),
        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: subtitle == null
            ? null
            : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: enabled
            ? const Icon(CupertinoIcons.chevron_forward, size: 16)
            : const Icon(CupertinoIcons.lock, size: 15),
      ),
    );
  }
}
