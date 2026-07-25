import '../services/chat_service.dart';
import 'attachment_module.dart';
import 'default_attachment_modules.dart';
import 'delegates/nexus_contacts_attachment_delegate.dart';
import 'delegates/nexus_ios_location_attachment_delegate.dart';
import 'modules/file_attachment_module.dart';
import 'modules/gallery_attachment_module.dart';

export 'delegates/nexus_contacts_attachment_delegate.dart';
export 'delegates/nexus_ios_location_attachment_delegate.dart';

/// The production attachment registry for the iOS Nexus client.
///
/// Keeping this factory separate from the generic hub means widget tests and
/// non-iOS embeddings continue to use deterministic empty delegates.
AttachmentModuleRegistry createNexusIOSAttachmentModuleRegistry({
  required ChatService chatService,
  GalleryAttachmentPicker? galleryPicker,
  FileAttachmentPicker filePicker = const SystemFileAttachmentPicker(),
  int? maxFileBytes,
}) {
  return createDefaultAttachmentModuleRegistry(
    galleryPicker: galleryPicker,
    filePicker: filePicker,
    locationDelegate: const NexusIOSLocationAttachmentDelegate(),
    contactDelegate: NexusContactsAttachmentDelegate(chatService),
    maxFileBytes: maxFileBytes,
  );
}
