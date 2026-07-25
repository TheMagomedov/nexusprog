import 'package:flutter/widgets.dart';

/// An IndexedStack that creates a tab only when it is selected for the first
/// time, then retains that subtree and its state.
class LazyIndexedStack extends StatefulWidget {
  const LazyIndexedStack({
    super.key,
    required this.index,
    required this.builders,
  });

  final int index;
  final List<WidgetBuilder> builders;

  @override
  State<LazyIndexedStack> createState() => _LazyIndexedStackState();
}

class _LazyIndexedStackState extends State<LazyIndexedStack> {
  late List<Widget?> _children;

  @override
  void initState() {
    super.initState();
    _children = List<Widget?>.filled(widget.builders.length, null);
    _materialize(widget.index);
  }

  @override
  void didUpdateWidget(covariant LazyIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.builders.length != widget.builders.length) {
      final next = List<Widget?>.filled(widget.builders.length, null);
      final retained = _children.length < next.length
          ? _children.length
          : next.length;
      for (var i = 0; i < retained; i++) {
        next[i] = _children[i];
      }
      _children = next;
    }
    _materialize(widget.index);
  }

  void _materialize(int index) {
    if (index < 0 || index >= _children.length) return;
    _children[index] ??= Builder(builder: widget.builders[index]);
  }

  @override
  Widget build(BuildContext context) {
    _materialize(widget.index);
    return IndexedStack(
      index: widget.index,
      children: List<Widget>.generate(
        _children.length,
        (index) => _children[index] ?? const SizedBox.shrink(),
        growable: false,
      ),
    );
  }
}
