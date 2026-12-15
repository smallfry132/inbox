//! Inbox's mail logic without a UI: the Rust port of `Sources/InboxCore`.

pub mod account;
pub mod code;
pub mod dates;
pub mod demo;
pub mod folder;
pub mod message;
pub mod mime;
pub mod organize;
pub mod outgoing;
pub mod provider;
pub mod reading;
pub mod safety;

pub use folder::{Folder, Role};
pub use message::{Address, MessageSummary};
pub use provider::Provider;
