//! The PC's end of the line: HELLO, INPUT, BYE, and the console bytes between them. No port and no clock: the caller
//! passes the time in milliseconds and carries the bytes.
use crate::frame::{frame, Decoder, Item, BYE, DLE, HELLO, INPUT};
use std::collections::VecDeque;

const HELLO_MS: u64 = 1000;
/// An answer that has not come by then is asked for again, so one lost answer does not make the line look dead.
const AGAIN_MS: u64 = 300;
const SILENT_MS: u64 = 1500;
/// So long console bytes wait at the start for the first answer.
const LOOK_MS: u64 = 500;
const MOVE_MS: u64 = 8;
const STATE_MS: u64 = 250;
const BYE_MS: u64 = 300;
/// Console bytes leave no faster than 115,200 baud carries them, so that a long paste neither blocks the port nor
/// keeps HELLO and INPUT waiting.
const BYTES_PER_MS: u64 = 11;
const BURST: u64 = 256;
/// Movement of one frame; the board cuts off beyond 2047, and a lost frame adds its movement to the next.
const MAX_STEP: i32 = 1000;
const MAX_WHEEL: i32 = 16;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Held {
    pub modifiers: u8,
    pub keys: [u8; 6],
    /// 1 left, 2 right, 4 middle.
    pub buttons: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    /// Before the first answer.
    Looking,
    Plain,
    Framed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Status {
    pub mode: Mode,
    /// From HELLO's answer: 2 Nano, 8 138K.
    pub machine: Option<u8>,
    /// As the board counts them.
    pub board_bad: u16,
    pub board_lost: u16,
    /// Frames to the PC that were dropped.
    pub bad: u32,
}

pub fn machine_name(m: u8) -> String {
    match m {
        2 => "Nano 20K (68030)".into(),
        8 => "Console 138K (68040)".into(),
        _ => format!("machine {m}"),
    }
}

pub struct Line {
    decoder: Decoder,
    status: Status,
    started: u64,
    /// Never send HELLO: for boards without the link.
    plain_only: bool,
    answered: u64,
    hello_sent: Option<u64>,
    asked_again: bool,
    console: VecDeque<u8>,
    console_sent: u64,
    /// Keys held, in the order they were pressed.
    keys: Vec<u8>,
    buttons: u8,
    changes: VecDeque<Held>,
    sent: Held,
    dx: i32,
    dy: i32,
    wheel: i32,
    x: u16,
    y: u16,
    w: u8,
    input_sent: u64,
    closing: Option<(u64, u8)>,
    closed: bool,
}

impl Line {
    pub fn new(now: u64, plain_only: bool) -> Line {
        Line {
            decoder: Decoder::default(),
            status: Status {
                mode: if plain_only { Mode::Plain } else { Mode::Looking },
                machine: None,
                board_bad: 0,
                board_lost: 0,
                bad: 0,
            },
            started: now,
            plain_only,
            answered: 0,
            hello_sent: None,
            asked_again: false,
            console: VecDeque::new(),
            console_sent: 0,
            keys: Vec::new(),
            buttons: 0,
            changes: VecDeque::new(),
            sent: Held::default(),
            dx: 0,
            dy: 0,
            wheel: 0,
            x: 0,
            y: 0,
            w: 0,
            input_sent: 0,
            closing: None,
            closed: false,
        }
    }

    pub fn status(&self) -> Status {
        self.status
    }

    fn framed(&self) -> bool {
        self.status.mode == Mode::Framed
    }

    /// Bytes from the port; console bytes are appended to `console`.
    pub fn receive(&mut self, now: u64, data: &[u8], console: &mut Vec<u8>) {
        let mut items = Vec::new();
        for &b in data {
            let framed = self.framed();
            self.decoder.byte(b, framed, now, &mut items);
            self.take_items(now, &mut items, console);
        }
    }

    /// The passage of time: pauses and timeouts.
    pub fn poll(&mut self, now: u64, console: &mut Vec<u8>) {
        let mut items = Vec::new();
        self.decoder.poll(self.framed(), now, &mut items);
        self.take_items(now, &mut items, console);
        match self.status.mode {
            Mode::Framed if now.saturating_sub(self.answered) >= SILENT_MS => self.plain(),
            Mode::Looking if now.saturating_sub(self.started) >= LOOK_MS => self.status.mode = Mode::Plain,
            _ => {}
        }
        if let Some((at, tries)) = self.closing {
            if !self.closed && now.saturating_sub(at) >= BYE_MS && (tries >= 2 || !self.framed()) {
                self.closed = true;
            }
        }
    }

    fn plain(&mut self) {
        self.status.mode = Mode::Plain;
        self.changes.clear();
        (self.dx, self.dy, self.wheel) = (0, 0, 0);
    }

    fn take_items(&mut self, now: u64, items: &mut Vec<Item>, console: &mut Vec<u8>) {
        for item in items.drain(..) {
            match item {
                Item::Console(b) => console.push(b),
                Item::Bad => self.status.bad += 1,
                Item::Frame(HELLO, d) if d.len() == 6 && d[0] == 1 && !self.plain_only => {
                    self.status.machine = Some(d[1]);
                    self.status.board_bad = u16::from_be_bytes([d[2], d[3]]);
                    self.status.board_lost = u16::from_be_bytes([d[4], d[5]]);
                    self.answered = now;
                    self.hello_sent = self.hello_sent.or(Some(now));
                    self.asked_again = false;
                    if !self.framed() && self.closing.is_none() {
                        self.status.mode = Mode::Framed;
                        // At once, as the first INPUT only sets the board's counters.
                        self.changes.clear();
                        self.changes.push_back(self.held());
                    }
                }
                Item::Frame(BYE, _) => {
                    self.plain();
                    self.closed |= self.closing.is_some();
                }
                Item::Frame(..) => {}
            }
        }
    }

    // ---- what the user does

    pub fn send_console(&mut self, data: &[u8]) {
        self.console.extend(data);
    }

    /// A key by its USB HID usage; e0 to e7 are the modifiers.
    pub fn key(&mut self, usage: u8, down: bool) {
        if usage < 4 {
            return;
        }
        let had = self.keys.contains(&usage);
        if down && !had {
            self.keys.push(usage);
        } else if !down && had {
            self.keys.retain(|&k| k != usage);
        } else {
            return;
        }
        self.changed();
    }

    /// 0 left, 1 right, 2 middle.
    pub fn button(&mut self, n: u8, down: bool) {
        let bit = 1 << (n & 7);
        let b = if down { self.buttons | bit } else { self.buttons & !bit };
        if b != self.buttons {
            self.buttons = b;
            self.changed();
        }
    }

    /// Relative movement; positive is right, down, and the wheel turned away.
    pub fn motion(&mut self, dx: i32, dy: i32, wheel: i32) {
        if self.framed() && self.closing.is_none() {
            self.dx = self.dx.saturating_add(dx);
            self.dy = self.dy.saturating_add(dy);
            self.wheel = self.wheel.saturating_add(wheel);
        }
    }

    /// Everything up, and told to the board even if nothing was down.
    pub fn release_all(&mut self) {
        self.keys.clear();
        self.buttons = 0;
        (self.dx, self.dy, self.wheel) = (0, 0, 0);
        self.changed();
    }

    pub fn held(&self) -> Held {
        let mut h = Held { buttons: self.buttons, ..Held::default() };
        let mut n = 0;
        for &k in &self.keys {
            if (0xe0..=0xe7).contains(&k) {
                h.modifiers |= 1 << (k - 0xe0);
            } else if n < 6 {
                h.keys[n] = k;
                n += 1;
            }
        }
        h
    }

    fn changed(&mut self) {
        if self.framed() && self.closing.is_none() {
            let h = self.held();
            self.changes.push_back(h);
        }
    }

    /// Nothing of the user's is waiting to be sent.
    pub fn drained(&self) -> bool {
        self.console.is_empty() && self.changes.is_empty() && (self.dx, self.dy, self.wheel) == (0, 0, 0)
    }

    /// Leave the line plain. `closed` says when it is over.
    pub fn bye(&mut self, now: u64) {
        if self.closing.is_some() {
            return;
        }
        if self.framed() {
            self.release_all();
            self.closing = Some((now.saturating_sub(BYE_MS), 0));
        } else {
            self.closing = Some((now, 2));
        }
    }

    pub fn closed(&self) -> bool {
        self.closed
    }

    // ---- what goes to the port

    fn input(&mut self, h: Held, out: &mut Vec<u8>) {
        let dx = self.dx.clamp(-MAX_STEP, MAX_STEP);
        let dy = self.dy.clamp(-MAX_STEP, MAX_STEP);
        let dw = self.wheel.clamp(-MAX_WHEEL, MAX_WHEEL);
        self.dx -= dx;
        self.dy -= dy;
        self.wheel -= dw;
        self.x = self.x.wrapping_add(dx as u16);
        self.y = self.y.wrapping_add(dy as u16);
        self.w = self.w.wrapping_add(dw as u8);
        let mut d = [0; 13];
        d[0] = h.modifiers;
        d[1..7].copy_from_slice(&h.keys);
        d[7] = h.buttons;
        d[8..10].copy_from_slice(&self.x.to_be_bytes());
        d[10..12].copy_from_slice(&self.y.to_be_bytes());
        d[12] = self.w;
        out.extend(frame(INPUT, &d));
        self.sent = h;
    }

    pub fn transmit(&mut self, now: u64) -> Vec<u8> {
        let mut out = Vec::new();
        // The time first: after a long stop nothing framed may go to a board that is plain again.
        if self.framed() && now.saturating_sub(self.answered) >= SILENT_MS {
            self.plain();
        }
        if !self.plain_only && self.closing.is_none() {
            let again = self.framed() && !self.asked_again && self.hello_sent.is_some_and(|t| t > self.answered && now - t >= AGAIN_MS);
            if self.hello_sent.is_none_or(|t| now.saturating_sub(t) >= HELLO_MS) {
                out.extend(frame(HELLO, &[1, 0]));
                self.hello_sent = Some(now);
                self.asked_again = false;
            } else if again {
                out.extend(frame(HELLO, &[1, 0]));
                self.asked_again = true;
            }
        }
        if self.framed() {
            if !self.changes.is_empty() {
                while let Some(h) = self.changes.pop_front() {
                    self.input(h, &mut out);
                    self.input(h, &mut out);
                }
                self.input_sent = now;
            } else if self.closing.is_none() {
                let moving = (self.dx, self.dy, self.wheel) != (0, 0, 0);
                let since = now.saturating_sub(self.input_sent);
                if (moving && since >= MOVE_MS) || since >= STATE_MS {
                    self.input(self.sent, &mut out);
                    self.input_sent = now;
                }
            }
        }
        if self.status.mode != Mode::Looking && !self.console.is_empty() {
            let n = (now.saturating_sub(self.console_sent).min(BURST) * BYTES_PER_MS).min(BURST);
            if n > 0 {
                self.console_sent = now;
            }
            for b in self.console.drain(..(n as usize).min(self.console.len())) {
                out.push(b);
                if b == DLE && self.status.mode == Mode::Framed {
                    out.push(DLE);
                }
            }
        }
        if let Some((at, tries)) = self.closing {
            if self.framed() && tries < 2 && now.saturating_sub(at) >= BYE_MS {
                out.extend(frame(BYE, &[0]));
                self.closing = Some((now, tries + 1));
            }
        }
        out
    }

    /// How long the caller may sleep if no byte and no input arrives.
    pub fn idle_ms(&self, now: u64) -> u64 {
        if (self.dx, self.dy, self.wheel) != (0, 0, 0) {
            (self.input_sent + MOVE_MS).saturating_sub(now).max(1)
        } else if !self.console.is_empty() {
            2
        } else if self.decoder.waiting() {
            5
        } else {
            10
        }
    }
}
