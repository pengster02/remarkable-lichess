//! Pure application logic for the reMarkable Lichess client.
//! Deliberately has no dependency on `appload-client` — see this plan's
//! Global Constraints. Later tasks add `pub mod protocol;`, `pub mod lichess;`,
//! `pub mod game;` here, and `#[cfg(feature = "transport")] pub mod backend_app;`
//! once Task 8 introduces it.

pub mod protocol;
pub mod chat;
pub mod qr;
pub mod lichess;
pub mod game;
pub mod pgn_export;
pub mod settings;
pub mod variations;
mod storage;
#[cfg(feature = "transport")]
pub use storage::{claim_and_clean, ConfigClaim};
mod boot_clock;

#[cfg(any(feature = "transport", test))]
pub mod credentials;
#[cfg(any(feature = "transport", test))]
mod lost_challenges;

#[cfg(feature = "transport")]
pub mod backend_app;
#[cfg(feature = "transport")]
pub mod appload_socket;
mod wake_timer;
