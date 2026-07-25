import 'dart:async';

class ContactEvents {
  ContactEvents._();

  static final _controller = StreamController<void>.broadcast();

  static Stream<void> get changed => _controller.stream;

  static void notifyChanged() {
    if (!_controller.isClosed) _controller.add(null);
  }
}
