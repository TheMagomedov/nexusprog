/// Public integration surface for the Nexus attachment hub.
///
/// Typical chat integration owns one [AttachmentCoordinator], puts
/// [NexusAttachmentHubOverlay] as the last child of the chat's root Stack, and
/// calls `coordinator.open(sourceFrame: frame)` from [NexusAttachmentButton].
/// Contexts such as message editing can pass `allowedCategories` to
/// [AttachmentCoordinator.open]; omitting it preserves the complete category
/// dock.
library;

export 'attachment_coordinator.dart';
export 'attachment_draft_store.dart';
export 'attachment_models.dart';
export 'attachment_module.dart';
export 'attachment_typed_transport.dart';
export 'default_attachment_modules.dart';
export 'production_attachment_delegates.dart';
export 'modules/checklist_attachment_module.dart';
export 'modules/contact_attachment_module.dart';
export 'modules/file_attachment_module.dart';
export 'modules/gallery_attachment_module.dart';
export 'modules/location_attachment_module.dart';
export 'modules/poll_attachment_module.dart';
export 'ui/attachment_module_widgets.dart';
export 'ui/nexus_attachment_button.dart';
export 'ui/nexus_attachment_category_dock.dart';
export 'ui/nexus_attachment_hub_overlay.dart';
export 'ui/nexus_attachment_map.dart';
