//! Mail kept on this computer and the servers it comes from.

pub mod db;
pub mod imap;

pub use db::{Body, MailDb};
