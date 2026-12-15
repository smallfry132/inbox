//! Inbox's mail logic without a UI: the Rust port of `Sources/InboxCore`.

pub mod code;
pub mod demo;
pub mod folder;
pub mod message;
pub mod provider;
pub mod reading;

pub use folder::{Folder, Role};
pub use message::{Address, MessageSummary};
pub use provider::Provider;
