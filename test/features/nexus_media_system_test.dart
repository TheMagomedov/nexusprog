import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/nexus_media_system.dart';
void main(){
 test('forward strips protected sources and hidden captions',(){final d=ForwardDraft(id:'d',accountId:'a',sources:[const ForwardSourceReference(id:'1',sourceChatId:'c',sourceMessageId:'m',contentType:'photo',caption:'secret',captionMode:ForwardCaptionMode.hide),const ForwardSourceReference(id:'2',sourceChatId:'c',sourceMessageId:'x',contentType:'photo',protectedContent:true)]);expect(d.sendableSources,hasLength(1));expect(d.encode(),isNot(contains('secret')));});
 test('peek never advances read',(){final g=ReadTrackingGate();expect(g.allow(ReadAdvanceReason.fullChatVisibility),isFalse);g.mode=ChatPresentationMode.full;expect(g.allow(ReadAdvanceReason.fullChatVisibility),isTrue);});
 test('rate profiles are category specific',(){final c=NexusPlaybackRateCoordinator();expect(c.optionsFor(NexusPlaybackCategory.voiceMessage).map((e)=>e.value),contains(1.7));expect(c.optionsFor(NexusPlaybackCategory.music),hasLength(1));});
 test('thumbnail requests deduplicate',()async{final p=NexusThumbnailPipeline();const d=ChatListMediaThumbnail('t');expect(await p.thumbnail(d),await p.thumbnail(d));});
}
