//! Mail kept on this computer and the servers it comes from.

pub mod db;
pub mod imap;
pub mod oauth;
pub mod secrets;
pub mod smtp;

pub use db::{Body, MailDb};
