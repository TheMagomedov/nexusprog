enum ForwardAttributionRequest { showSender, hideSender }

enum ForwardCaptionMode { show, hide }

class ForwardSourceReference {
  const ForwardSourceReference({
    required this.id,
    required this.sourceChatId,
    required this.sourceMessageId,
    required this.contentType,
    this.caption,
    this.protectedContent = false,
    this.captionMode = ForwardCaptionMode.show,
    this.sourceRevision = 0,
    this.publicPost = false,
    this.paidContent = false,
    this.viewOnce = false,
    this.deleted = false,
    this.serviceMessage = false,
    this.noForward = false,
    this.sourceAccess = true,
    this.channelPost = false,
    this.postLink,
  });
  final String id, sourceChatId, sourceMessageId, contentType;
  final String? caption;
  final bool protectedContent;
  final ForwardCaptionMode captionMode;
  final int sourceRevision;
  final bool publicPost;
  final bool paidContent;
  final bool viewOnce;
  final bool deleted;
  final bool serviceMessage;
  final bool noForward;
  final bool sourceAccess;
  final bool channelPost;
  final Uri? postLink;

  bool get canForward =>
      !protectedContent &&
      !paidContent &&
      !viewOnce &&
      !deleted &&
      !serviceMessage &&
      !noForward &&
      sourceAccess;

  bool get canQuickForward => canForward && (channelPost || publicPost);
}

class ForwardDraft {
  const ForwardDraft({
    required this.id,
    required this.accountId,
    required this.sources,
    this.destinationChatIds = const <String>[],
    this.comment,
    this.sendSilently = false,
    this.attribution = ForwardAttributionRequest.showSender,
  });
  final String id, accountId;
  final List<ForwardSourceReference> sources;
  final List<String> destinationChatIds;
  final String? comment;
  final bool sendSilently;
  final ForwardAttributionRequest attribution;
  List<ForwardSourceReference> get sendableSources =>
      sources.where((s) => s.canForward).toList();
}
