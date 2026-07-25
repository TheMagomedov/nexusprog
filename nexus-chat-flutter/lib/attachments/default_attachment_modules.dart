import '../services/upload_limits.dart';
import 'attachment_module.dart';
import 'attachment_models.dart';
import 'modules/checklist_attachment_module.dart';
import 'modules/contact_attachment_module.dart';
import 'modules/file_attachment_module.dart';
import 'modules/gallery_attachment_module.dart';
import 'modules/location_attachment_module.dart';
import 'modules/poll_attachment_module.dart';

/// Creates the standard Nexus attachment plug-in registry.
///
/// Platform-facing services are injected so the hub stays testable and can be
/// embedded in the chat without knowing about picker or location details.
AttachmentModuleRegistry createDefaultAttachmentModuleRegistry({
  GalleryAttachmentPicker? galleryPicker,
  FileAttachmentPicker filePicker = const SystemFileAttachmentPicker(),
  LocationAttachmentDelegate locationDelegate =
      const UnavailableLocationAttachmentDelegate(),
  ContactAttachmentDelegate contactDelegate =
      const EmptyContactAttachmentDelegate(),
  int? maxFileBytes,
}) {
  return AttachmentModuleRegistry(<AttachmentCategory, AttachmentModuleFactory>{
    AttachmentCategory.gallery: (dependencies) => GalleryAttachmentModule(
      dependencies: dependencies,
      picker: galleryPicker,
    ),
    AttachmentCategory.file: (dependencies) => FileAttachmentModule(
      dependencies: dependencies,
      picker: filePicker,
      maxFileBytes: maxFileBytes ?? UploadLimits.maxMediaBytes,
    ),
    AttachmentCategory.location: (dependencies) => LocationAttachmentModule(
      dependencies: dependencies,
      delegate: locationDelegate,
    ),
    AttachmentCategory.poll: (dependencies) =>
        PollAttachmentModule(dependencies: dependencies),
    AttachmentCategory.checklist: (dependencies) =>
        ChecklistAttachmentModule(dependencies: dependencies),
    AttachmentCategory.contact: (dependencies) => ContactAttachmentModule(
      dependencies: dependencies,
      delegate: contactDelegate,
    ),
  });
}
