/// Unified Nexus Browser Workspace public API.
///
/// Integration sequence:
/// 1. Construct one account-scoped [NexusBrowserWorkspaceCoordinator].
/// 2. Call `initialize()` once.
/// 3. Call `openWeb(...)` or `openDocumentAsset(...)` from a message bubble.
/// 4. Present [NexusBrowserWorkspaceScreen.route] above the application shell.
library;

export 'account_workspace_host.dart';
export 'documents/document_tab_coordinator.dart';
export 'documents/download_manager.dart';
export 'documents/renderer_registry.dart';
export 'documents/security_validator.dart';
export 'domain/document_models.dart';
export 'domain/quick_view_models.dart';
export 'domain/workspace_models.dart';
export 'integration/dio_quick_view_service.dart';
export 'integration/document_cache.dart';
export 'integration/browser_video_pip_bridge.dart';
export 'integration/document_source_runtime.dart';
export 'integration/production_browser_workspace.dart';
export 'integration/production_download_transport.dart';
export 'integration/realtime_event_decoder.dart';
export 'quick_view/article_view.dart';
export 'quick_view/eligibility_engine.dart';
export 'quick_view/extraction_pipeline.dart';
export 'quick_view/quick_view_controls.dart';
export 'quick_view/sanitizer.dart';
export 'quick_view/search_index.dart';
export 'resource_budget.dart';
export 'security/browser_security_coordinator.dart';
export 'storage/browser_tab_store.dart';
export 'storage/quick_view_offline_store.dart';
export 'ui/document_controls.dart';
export 'ui/native_browser_web_view.dart';
export 'ui/workspace_screen.dart';
export 'workspace_coordinator.dart';
export 'workspace_event_processor.dart';
