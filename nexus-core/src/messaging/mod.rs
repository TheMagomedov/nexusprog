//! Independent messaging contracts used by isolated storage qualification.
//! Native-source import preserves records without replacing the active chat
//! writer. Presentation, rich structural editing and transport remain outside
//! this boundary.

pub mod app_history_page;
pub mod draft;
pub mod history;
pub mod operation_receipt;
pub mod rest_attachment;
pub mod rest_text;
