enum ChatListPreviewKind { text,photo,video,animation,sticker,voice,audio,file,album,oneTimeMedia,protectedContent,deleted }
class ChatListMediaThumbnail { const ChatListMediaThumbnail(this.reference,{this.version='' }); final String reference,version; }
class ChatListLastMessagePreview { const ChatListLastMessagePreview({required this.messageId,required this.kind,this.text,this.thumbnail,this.protectedContent=false}); final String messageId; final ChatListPreviewKind kind; final String? text; final ChatListMediaThumbnail? thumbnail; final bool protectedContent; }
class ChatListRowModel { const ChatListRowModel({required this.id,required this.accountId,required this.chatId,required this.title,this.lastMessage,this.unreadCount=0}); final String id,accountId,chatId,title; final ChatListLastMessagePreview? lastMessage; final int unreadCount; }
enum ChatPresentationMode { full,readOnlyPeek }
enum ReadAdvanceReason { fullChatVisibility,explicitMarkRead }
class ReadTrackingGate { ChatPresentationMode mode=ChatPresentationMode.readOnlyPeek; bool allow(ReadAdvanceReason r)=>mode==ChatPresentationMode.full; }
class NexusThumbnailPipeline { final _cache=<String,String>{}; final _pending=<String,Future<String>>{}; Future<String> thumbnail(ChatListMediaThumbnail d)=>_cache[d.reference]!=null?Future.value(_cache[d.reference]):(_pending[d.reference]??=Future.value(d.reference).then((v){_cache[d.reference]=v;_pending.remove(d.reference);return v;})); void invalidate(String ref)=>_cache.remove(ref); }
class ChatPeekCoordinator { final gate=ReadTrackingGate(); void commit()=>gate.mode=ChatPresentationMode.full; void dismiss()=>gate.mode=ChatPresentationMode.readOnlyPeek; }
