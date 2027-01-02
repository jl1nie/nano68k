//! The board's end of the line, as docs/host/README.md and rtl/system/host_link.sv have it. Its own CRC and framing, so
//! that a mistake in the program's is not mirrored here.
#![allow(dead_code)]

const DLE: u8 = 0x10;
const HELLO: [u8; 7] = [0x10, 0x20, 0x02, 0x01, 0x00, 0xee, 0xdf];

fn crc(data: &[u8]) -> u16 {
    let mut r: u16 = 0xffff;
    for &d in data {
        for i in (0..8).rev() {
            let top = (r >> 15) ^ u16::from(d >> i & 1);
            r <<= 1;
            if top != 0 {
                r ^= 0x1021;
            }
        }
    }
    r
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Report {
    pub modifiers: u8,
    pub keys: [u8; 6],
    pub buttons: u8,
    pub dx: i32,
    pub dy: i32,
    pub wheel: i32,
}

#[derive(Default)]
pub struct Model {
    pub framed: bool,
    held: usize,
    body: Vec<u8>,
    /// Inside a frame: after the DLE.
    state_open: bool,
    last_byte: u64,
    last_good: u64,
    last_input: u64,
    pub bad: u16,
    have: bool,
    armed: bool,
    xyw: (u16, u16, u8),
    /// What the CPU's receive FIFO got.
    pub cpu: Vec<u8>,
    /// For the PC.
    pub out: Vec<u8>,
    pub reports: Vec<Report>,
    /// Good frames by code, for the tests' counting.
    pub inputs: usize,
    pub byes: usize,
    pub hellos: usize,
}

/// Movement between two frames, cut off at 2047 either way.
fn clip(d: u16) -> i32 {
    i32::from(d as i16).clamp(-2047, 2047)
}

impl Model {
    /// The circuit loaded again: plain, and all forgotten.
    pub fn reload(&mut self) {
        let (cpu, out, reports) = (std::mem::take(&mut self.cpu), std::mem::take(&mut self.out), std::mem::take(&mut self.reports));
        *self = Model { cpu, out, reports, ..Model::default() };
    }

    /// A program on the board writes to the serial port.
    pub fn print(&mut self, data: &[u8]) {
        for &b in data {
            self.out.push(b);
            if b == DLE && self.framed {
                self.out.push(DLE);
            }
        }
    }

    pub fn receive(&mut self, now: u64, data: &[u8]) {
        for &b in data {
            self.tick(now);
            self.byte(now, b);
            self.last_byte = now;
        }
    }

    fn byte(&mut self, now: u64, b: u8) {
        if !self.framed {
            if b == HELLO[self.held] {
                self.held += 1;
                if self.held == HELLO.len() {
                    self.held = 0;
                    self.framed = true;
                    self.have = false;
                    self.state_open = false;
                    self.last_good = now;
                    self.answer_hello();
                }
            } else {
                self.cpu.extend_from_slice(&HELLO[..self.held]);
                let again = self.held != 0;
                self.held = 0;
                if again {
                    self.byte(now, b);
                } else {
                    self.cpu.push(b);
                }
            }
            return;
        }
        if !self.state_open {
            if b == DLE {
                self.state_open = true;
                self.body.clear();
            } else {
                self.cpu.push(b);
            }
            return;
        }
        if self.body.is_empty() {
            if b == DLE {
                self.cpu.push(DLE);
                self.state_open = false;
            } else if !(0x20..0x80).contains(&b) {
                self.bad = self.bad.wrapping_add(1);
                self.state_open = false;
            } else {
                self.body.push(b);
            }
            return;
        }
        self.body.push(b);
        let len = usize::from(self.body[1]);
        if len == 0 || len > 64 {
            self.bad = self.bad.wrapping_add(1);
            self.state_open = false;
        } else if self.body.len() == len + 4 {
            self.state_open = false;
            let data = self.body[2..len + 2].to_vec();
            if crc(&self.body) != 0 {
                self.bad = self.bad.wrapping_add(1);
                return;
            }
            match (self.body[0], len) {
                (0x20, 2) if data == [1, 0] => {
                    self.last_good = now;
                    self.answer_hello();
                }
                (0x21, 13) => {
                    self.last_good = now;
                    self.input(now, &data);
                }
                (0x22, 1) if data == [0] => {
                    self.byes += 1;
                    self.answer(0x22, &[0]);
                    self.framed = false;
                }
                _ => self.bad = self.bad.wrapping_add(1),
            }
        }
    }

    fn answer(&mut self, code: u8, data: &[u8]) {
        let mut f = vec![code, data.len() as u8];
        f.extend_from_slice(data);
        let c = crc(&f);
        self.out.push(DLE);
        self.out.extend(f);
        self.out.extend(c.to_be_bytes());
    }

    fn answer_hello(&mut self) {
        self.hellos += 1;
        let bad = self.bad.to_be_bytes();
        self.answer(0x20, &[1, 2, bad[0], bad[1], 0, 0]);
    }

    fn input(&mut self, now: u64, d: &[u8]) {
        self.inputs += 1;
        let x = u16::from_be_bytes([d[8], d[9]]);
        let y = u16::from_be_bytes([d[10], d[11]]);
        let (dx, dy, wheel) = if self.have {
            (clip(x.wrapping_sub(self.xyw.0)), clip(y.wrapping_sub(self.xyw.1)), i32::from(d[12].wrapping_sub(self.xyw.2) as i8))
        } else {
            (0, 0, 0)
        };
        self.xyw = (x, y, d[12]);
        self.have = true;
        self.armed = true;
        self.last_input = now;
        self.reports.push(Report { modifiers: d[0], keys: d[1..7].try_into().unwrap(), buttons: d[7], dx, dy, wheel });
    }

    pub fn tick(&mut self, now: u64) {
        if now.saturating_sub(self.last_byte) > 50 {
            if self.held != 0 {
                self.cpu.extend_from_slice(&HELLO[..self.held]);
                self.held = 0;
            }
            if self.state_open {
                self.state_open = false;
                self.bad = self.bad.wrapping_add(1);
            }
        }
        if self.armed && now.saturating_sub(self.last_input) > 1000 {
            self.armed = false;
            self.reports.push(Report { modifiers: 0, keys: [0; 6], buttons: 0, dx: 0, dy: 0, wheel: 0 });
        }
        if self.framed && now.saturating_sub(self.last_good) > 3000 {
            self.framed = false;
            self.state_open = false;
        }
    }

    /// The state the CPU was told last.
    pub fn state(&self) -> ([u8; 6], u8, u8) {
        self.reports.last().map(|r| (r.keys, r.modifiers, r.buttons)).unwrap_or_default()
    }

    pub fn sums(&self) -> (i32, i32, i32) {
        self.reports.iter().fold((0, 0, 0), |a, r| (a.0 + r.dx, a.1 + r.dy, a.2 + r.wheel))
    }
}

pub mod server;
