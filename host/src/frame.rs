//! Frames and console bytes on the serial line, as the PC receives them (docs/host/README.md, "The line").

pub const DLE: u8 = 0x10;
pub const HELLO: u8 = 0x20;
pub const INPUT: u8 = 0x21;
pub const BYE: u8 = 0x22;
/// A frame that pauses this long is given up. The board uses 50 ms; the PC waits longer, as its reads come in lumps.
pub const PAUSE_MS: u64 = 100;

/// CRC-16 CCITT, start FFFF. Over data and its CRC it is 0.
pub fn crc16(data: &[u8]) -> u16 {
    data.iter().fold(0xffff, |mut c, &b| {
        c ^= u16::from(b) << 8;
        for _ in 0..8 {
            c = if c & 0x8000 != 0 { (c << 1) ^ 0x1021 } else { c << 1 };
        }
        c
    })
}

/// `DLE code length data CRC`.
pub fn frame(code: u8, data: &[u8]) -> Vec<u8> {
    debug_assert!((1..=64).contains(&data.len()));
    let mut v = vec![DLE, code, data.len() as u8];
    v.extend_from_slice(data);
    let c = crc16(&v[1..]);
    v.extend_from_slice(&c.to_be_bytes());
    v
}

#[derive(Debug, PartialEq, Eq)]
pub enum Item {
    Console(u8),
    Frame(u8, Vec<u8>),
    Bad,
}

/// The receiver. `framed` says what the PC believes about the line; on a plain line only the board's two answers are
/// looked for, and everything that is not exactly their beginning is console.
#[derive(Default)]
pub struct Decoder {
    held: Vec<u8>,
    last: u64,
}

impl Decoder {
    pub fn byte(&mut self, b: u8, framed: bool, now: u64, out: &mut Vec<Item>) {
        self.last = now;
        self.held.push(b);
        match self.held.len() {
            1 => {
                if b != DLE {
                    self.held.clear();
                    out.push(Item::Console(b));
                }
            }
            2 if framed => match b {
                DLE => {
                    self.held.clear();
                    out.push(Item::Console(DLE));
                }
                0x20..=0x7f => {}
                // No code: an undoubled 10 of a board that is plain again.
                _ => {
                    self.held.clear();
                    out.push(Item::Console(DLE));
                    out.push(Item::Console(b));
                }
            },
            n => {
                // On a plain line the beginning must be one of the answers'.
                if !framed && n <= 4 {
                    let hello = [DLE, HELLO, 6, 1];
                    let bye = [DLE, BYE, 1, 0];
                    if self.held != hello[..n] && self.held != bye[..n] {
                        self.held.pop();
                        self.flush(out);
                        self.byte(b, framed, now, out);
                        return;
                    }
                }
                if n < 3 {
                    return;
                }
                let len = usize::from(self.held[2]);
                if !(1..=64).contains(&len) {
                    self.held.clear();
                    out.push(Item::Bad);
                } else if n == len + 5 {
                    if crc16(&self.held[1..]) == 0 {
                        out.push(Item::Frame(self.held[1], self.held[3..n - 2].to_vec()));
                    } else {
                        out.push(Item::Bad);
                    }
                    self.held.clear();
                }
            }
        }
    }

    fn flush(&mut self, out: &mut Vec<Item>) {
        out.extend(self.held.drain(..).map(Item::Console));
    }

    /// Ends what was begun after a pause.
    pub fn poll(&mut self, framed: bool, now: u64, out: &mut Vec<Item>) {
        if self.held.is_empty() || now.saturating_sub(self.last) < PAUSE_MS {
            return;
        }
        // Held console bytes of a plain line are shown; a frame that was certainly begun is dropped.
        if framed || self.held.len() >= 4 {
            self.held.clear();
            out.push(Item::Bad);
        } else {
            self.flush(out);
        }
    }

    pub fn waiting(&self) -> bool {
        !self.held.is_empty()
    }
}
