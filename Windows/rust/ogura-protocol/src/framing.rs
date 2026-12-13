//! Messages on a connection: four bytes of length (little endian) and so many bytes of JSON (`MessageFraming.swift`)

use std::fmt;
use std::io::{self, Read, Write};

use serde::{de::DeserializeOwned, Serialize};

use crate::LONGEST_MESSAGE;

#[derive(Debug)]
pub enum FrameError {
    /// A message longer than `LONGEST_MESSAGE`: the connection is to be ended
    TooLong(usize),
    /// The connection ended in the middle of a message
    Truncated,
    Io(io::Error),
    /// A whole message that is not the JSON expected
    Json(serde_json::Error),
}

impl fmt::Display for FrameError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::TooLong(length) => write!(f, "a message of {length} bytes is too long"),
            Self::Truncated => write!(f, "the connection ended in the middle of a message"),
            Self::Io(error) => write!(f, "{error}"),
            Self::Json(error) => write!(f, "{error}"),
        }
    }
}

impl std::error::Error for FrameError {}

impl From<io::Error> for FrameError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<serde_json::Error> for FrameError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

/// The bytes of one message on the wire
pub fn frame(message: &[u8]) -> Vec<u8> {
    let mut bytes = Vec::with_capacity(4 + message.len());
    bytes.extend_from_slice(&(message.len() as u32).to_le_bytes());
    bytes.extend_from_slice(message);
    bytes
}

/// Takes messages apart from the bytes of a connection as they arrive, in pieces of any size (`MessageReader`)
#[derive(Default, Debug)]
pub struct MessageReader {
    buffer: Vec<u8>,
}

impl MessageReader {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn append(&mut self, bytes: &[u8]) {
        self.buffer.extend_from_slice(bytes);
    }

    /// Whether bytes of a message not yet whole are waiting
    pub fn has_partial(&self) -> bool {
        !self.buffer.is_empty()
    }

    /// The next whole message. None when more bytes are needed
    pub fn next_message(&mut self) -> Result<Option<Vec<u8>>, FrameError> {
        if self.buffer.len() < 4 {
            return Ok(None);
        }
        let length = u32::from_le_bytes([self.buffer[0], self.buffer[1], self.buffer[2], self.buffer[3]]) as usize;
        if length > LONGEST_MESSAGE {
            return Err(FrameError::TooLong(length));
        }
        if self.buffer.len() < 4 + length {
            return Ok(None);
        }
        let message = self.buffer[4..4 + length].to_vec();
        self.buffer.drain(..4 + length);
        Ok(Some(message))
    }
}

/// Writes one message: its JSON after its length
pub fn write_message<W: Write, T: Serialize>(writer: &mut W, message: &T) -> Result<(), FrameError> {
    let json = serde_json::to_vec(message)?;
    if json.len() > LONGEST_MESSAGE {
        return Err(FrameError::TooLong(json.len()));
    }
    writer.write_all(&frame(&json))?;
    writer.flush()?;
    Ok(())
}

/// Reads one message. None when the connection ended between messages
pub fn read_message<R: Read, T: DeserializeOwned>(reader: &mut R) -> Result<Option<T>, FrameError> {
    let mut length = [0u8; 4];
    match read_full(reader, &mut length)? {
        0 => return Ok(None),
        4 => {}
        _ => return Err(FrameError::Truncated),
    }
    let length = u32::from_le_bytes(length) as usize;
    if length > LONGEST_MESSAGE {
        return Err(FrameError::TooLong(length));
    }
    let mut message = vec![0u8; length];
    if read_full(reader, &mut message)? != length {
        return Err(FrameError::Truncated);
    }
    Ok(Some(serde_json::from_slice(&message)?))
}

/// Fills `buffer` unless the connection ends first: how much was read
fn read_full<R: Read>(reader: &mut R, buffer: &mut [u8]) -> io::Result<usize> {
    let mut filled = 0;
    while filled < buffer.len() {
        match reader.read(&mut buffer[filled..]) {
            Ok(0) => break,
            Ok(count) => filled += count,
            Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
            Err(error) => return Err(error),
        }
    }
    Ok(filled)
}
