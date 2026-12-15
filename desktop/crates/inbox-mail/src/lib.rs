//! Mail kept on this computer and the servers it comes from.

pub mod caldav;
pub mod db;
pub mod imap;
pub mod mcp;
pub mod oauth;
pub mod secrets;
pub mod smtp;
pub mod sync;

pub use db::{Body, MailDb};
pub use sync::{Action, Engine, Event};
