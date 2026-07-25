enum ChatPresentationMode { full, readOnlyPeek }

enum ReadAdvanceReason { fullChatVisibility, explicitMarkRead }

class ReadTrackingGate {
  ChatPresentationMode mode = ChatPresentationMode.readOnlyPeek;
  bool allow(ReadAdvanceReason r) => mode == ChatPresentationMode.full;
}
