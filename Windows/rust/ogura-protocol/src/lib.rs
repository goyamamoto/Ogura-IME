//! What a front end and Ogura's conversion server say to each other.
//!
//! This is the protocol of the Linux server (`Linux/server/Sources/OguraEngine/Protocol.swift` and
//! `MessageFraming.swift` in the Ogura repository), unchanged: JSON values, each after its length in four bytes (little
//! endian). A front end numbers its requests; the server answers each with the same number, in order, and in between
//! sends updates of its own (`Reply::id` is `None`: the conversion made in the background). What an input shows travels
//! whole each time, so the last one received is what to show.
//!
//! Field names and values are the Swift side's. Absent optional fields are left out, as Swift's `JSONEncoder` leaves out
//! `nil`; unknown fields are ignored on reading, as Swift's `JSONDecoder` ignores them.

mod framing;
mod messages;
mod updates;

pub use framing::{frame, read_message, write_message, FrameError, MessageReader};
pub use messages::*;
pub use updates::{Pending, Updates};

/// Changes when a front end of another version could not understand the server (`Protocol.version`)
pub const VERSION: i64 = 1;

/// No message is longer: a longer one ends the connection (`Protocol.longestMessage`)
pub const LONGEST_MESSAGE: usize = 1 << 20;
