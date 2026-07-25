import 'dart:async';

import 'package:flutter/material.dart';

/// General-dialog variant of the lifecycle-safe route boundary. This keeps
/// custom context menus from opening their next dialog while the outgoing
/// overlay and its inherited dependents are still being deactivated.
Future<T?> showLifecycleSafeGeneralDialog<T>({
  required BuildContext context,
  required RoutePageBuilder pageBuilder,
  bool barrierDismissible = false,
  String? barrierLabel,
  Color barrierColor = const Color(0x80000000),
  Duration transitionDuration = const Duration(milliseconds: 200),
  RouteTransitionsBuilder? transitionBuilder,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  bool? requestFocus,
}) async {
  final disposed = Completer<void>();
  var boundaryWasMounted = false;

  final result = await showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: barrierColor,
    transitionDuration: transitionDuration,
    transitionBuilder: transitionBuilder,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    anchorPoint: anchorPoint,
    requestFocus: requestFocus,
    pageBuilder: (routeContext, animation, secondaryAnimation) {
      boundaryWasMounted = true;
      return _ModalDisposalBoundary(
        onDisposed: () {
          if (!disposed.isCompleted) disposed.complete();
        },
        builder: (_) =>
            pageBuilder(routeContext, animation, secondaryAnimation),
      );
    },
  );

  if (boundaryWasMounted && !disposed.isCompleted) {
    await disposed.future;
  }
  await Future<void>.delayed(Duration.zero);
  return result;
}

/// Shows a dialog and resolves only after its overlay subtree has been fully
/// disposed. Use this whenever the caller owns a controller/focus node used by
/// the dialog or opens another route immediately after the dialog result.
Future<T?> showLifecycleSafeDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
  bool? requestFocus,
  AnimationStyle? animationStyle,
}) async {
  final disposed = Completer<void>();
  var boundaryWasMounted = false;

  final result = await showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    barrierLabel: barrierLabel,
    useSafeArea: useSafeArea,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    anchorPoint: anchorPoint,
    traversalEdgeBehavior: traversalEdgeBehavior,
    requestFocus: requestFocus,
    animationStyle: animationStyle,
    builder: (routeContext) {
      boundaryWasMounted = true;
      return _ModalDisposalBoundary(
        onDisposed: () {
          if (!disposed.isCompleted) disposed.complete();
        },
        builder: builder,
      );
    },
  );

  if (boundaryWasMounted && !disposed.isCompleted) {
    await disposed.future;
  }
  await Future<void>.delayed(Duration.zero);
  return result;
}

/// Shows a modal sheet but does not complete until its widget subtree has
/// actually been disposed after the reverse transition.
///
/// Flutter's normal route result completes when `Navigator.pop` starts. That
/// is intentionally earlier than [TransitionRoute.completed], so callers that
/// dispose controllers or push the next transient route immediately can race
/// the still-mounted outgoing sheet. This boundary makes the safe lifetime the
/// default without relying on a hard-coded animation delay.
Future<T?> showLifecycleSafeModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  Color? backgroundColor,
  Color? barrierColor,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  AnimationStyle? sheetAnimationStyle,
  bool? requestFocus,
}) async {
  final disposed = Completer<void>();
  var boundaryWasMounted = false;

  final result = await showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    backgroundColor: backgroundColor,
    barrierColor: barrierColor,
    elevation: elevation,
    shape: shape,
    clipBehavior: clipBehavior,
    constraints: constraints,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: showDragHandle,
    useSafeArea: useSafeArea,
    sheetAnimationStyle: sheetAnimationStyle,
    requestFocus: requestFocus,
    builder: (routeContext) {
      boundaryWasMounted = true;
      return _ModalDisposalBoundary(
        onDisposed: () {
          if (!disposed.isCompleted) disposed.complete();
        },
        builder: builder,
      );
    },
  );

  if (boundaryWasMounted && !disposed.isCompleted) {
    await disposed.future;
  }
  // State disposal happens while the overlay entry is being finalized. Yield
  // once so the next route cannot be inserted into that same teardown stack.
  await Future<void>.delayed(Duration.zero);
  return result;
}

class _ModalDisposalBoundary extends StatefulWidget {
  const _ModalDisposalBoundary({
    required this.onDisposed,
    required this.builder,
  });

  final VoidCallback onDisposed;
  final WidgetBuilder builder;

  @override
  State<_ModalDisposalBoundary> createState() => _ModalDisposalBoundaryState();
}

class _ModalDisposalBoundaryState extends State<_ModalDisposalBoundary> {
  @override
  void dispose() {
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
