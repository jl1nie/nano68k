//! Scripts without a window: `wait`, `send`, `key`, `type`, `move`, `button`, `sleep`, `shot` (host/README.md).
use crate::keys::{self, Layout, LSHIFT};
use crate::line::{Line, Mode};
use crate::shot::{Picture, Shot};
use std::collections::VecDeque;

const WAIT_MS: u64 = 10_000;
const SHOT_MS: u64 = 60_000;
/// A key typed by `type` or `key` stays so long down, and so long up.
const TAP_MS: u64 = 20;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Op {
    Wait { text: Vec<u8>, ms: u64, line: usize },
    Send(Vec<u8>),
    Pace { bytes: usize, ms: u64 },
    Key(u8, bool),
    Button(u8, bool),
    Move(i32, i32),
    Wheel(i32),
    Release,
    Sleep(u64),
    Shot { file: String, ms: u64, line: usize },
}

/// Splits a line into words; a word in double quotes may hold spaces and \r \n \t \e \\ \" \xNN.
fn words(s: &str) -> Result<Vec<(Vec<u8>, bool)>, String> {
    let mut out = Vec::new();
    let mut it = s.bytes().peekable();
    while let Some(&c) = it.peek() {
        if c.is_ascii_whitespace() {
            it.next();
        } else if c == b'#' {
            break;
        } else if c == b'"' {
            it.next();
            let mut w = Vec::new();
            loop {
                match it.next().ok_or("a quote is not closed")? {
                    b'"' => break,
                    b'\\' => w.push(match it.next().ok_or("a quote is not closed")? {
                        b'r' => b'\r',
                        b'n' => b'\n',
                        b't' => b'\t',
                        b'e' => 0x1b,
                        b'x' => {
                            let h: String = [it.next(), it.next()].into_iter().flatten().map(char::from).collect();
                            u8::from_str_radix(&h, 16).map_err(|_| "\\x takes two hex digits")?
                        }
                        b @ (b'\\' | b'"') => b,
                        b => return Err(format!("unknown escape \\{}", char::from(b))),
                    }),
                    b => w.push(b),
                }
            }
            out.push((w, true));
        } else {
            let mut w = Vec::new();
            while let Some(&c) = it.peek().filter(|c| !c.is_ascii_whitespace()) {
                w.push(c);
                it.next();
            }
            out.push((w, false));
        }
    }
    Ok(out)
}

/// `500`, `500ms` or `2s`.
fn duration(s: &str) -> Result<u64, String> {
    let (n, f) = if let Some(n) = s.strip_suffix("ms") {
        (n, 1.0)
    } else if let Some(n) = s.strip_suffix('s') {
        (n, 1000.0)
    } else {
        (s, 1.0)
    };
    let v: f64 = n.parse().map_err(|_| format!("not a time: {s}"))?;
    if !(0.0..=86_400_000.0).contains(&(v * f)) {
        return Err(format!("not a time: {s}"));
    }
    Ok((v * f) as u64)
}

fn tap(ops: &mut Vec<Op>, keys: &[u8]) {
    ops.extend(keys.iter().map(|&k| Op::Key(k, true)));
    ops.push(Op::Sleep(TAP_MS));
    ops.extend(keys.iter().rev().map(|&k| Op::Key(k, false)));
    ops.push(Op::Sleep(TAP_MS));
}

/// `file` reads the file of a `sendfile`.
pub fn parse(text: &str, mut layout: Layout, file: &mut dyn FnMut(&str) -> std::io::Result<Vec<u8>>) -> Result<Vec<Op>, String> {
    let mut ops = Vec::new();
    let mut timeout = WAIT_MS;
    for (n, source) in text.lines().enumerate() {
        let line = n + 1;
        (|| -> Result<(), String> {
            let w = words(source)?;
            let Some((cmd, _)) = w.first() else { return Ok(()) };
            let cmd = String::from_utf8_lossy(cmd).into_owned();
            let args = &w[1..];
            let arg = |i: usize| -> Result<String, String> {
                args.get(i).map(|a| String::from_utf8_lossy(&a.0).into_owned()).ok_or(format!("{cmd}: too few words"))
            };
            let text = |i: usize| -> Result<Vec<u8>, String> { args.get(i).map(|a| a.0.clone()).ok_or(format!("{cmd}: too few words")) };
            let num = |i: usize| -> Result<i32, String> { arg(i)?.parse().map_err(|_| format!("{cmd}: not a number")) };
            match (cmd.as_str(), args.len()) {
                ("layout", 1) => layout = arg(0)?.parse()?,
                ("timeout", 1) => timeout = duration(&arg(0)?)?,
                ("wait", 1) => ops.push(Op::Wait { text: text(0)?, ms: timeout, line }),
                ("wait", 2) => ops.push(Op::Wait { text: text(1)?, ms: duration(&arg(0)?)?, line }),
                ("shot", 1) => ops.push(Op::Shot { file: arg(0)?, ms: SHOT_MS, line }),
                ("shot", 2) => ops.push(Op::Shot { file: arg(1)?, ms: duration(&arg(0)?)?, line }),
                ("send", 0 | 1) => {
                    let mut t = args.first().map(|a| a.0.clone()).unwrap_or_default();
                    t.push(b'\r');
                    ops.push(Op::Send(t));
                }
                ("raw", 1) => ops.push(Op::Send(text(0)?)),
                ("sendfile", 1) => ops.push(Op::Send(file(&arg(0)?).map_err(|e| format!("{}: {e}", arg(0).unwrap_or_default()))?)),
                ("pace", 2) => ops.push(Op::Pace { bytes: num(0)?.max(0) as usize, ms: duration(&arg(1)?)? }),
                ("key", 1) => {
                    let keys = combination(layout, &arg(0)?)?;
                    tap(&mut ops, &keys);
                }
                ("key", 2) => {
                    let down = match arg(0)?.as_str() {
                        "down" => true,
                        "up" => false,
                        _ => return Err("key [down|up] NAME".into()),
                    };
                    for k in combination(layout, &arg(1)?)? {
                        ops.push(Op::Key(k, down));
                    }
                    ops.push(Op::Sleep(TAP_MS));
                }
                ("type", 1) => {
                    for c in String::from_utf8(text(0)?).map_err(|_| "type: not text")?.chars() {
                        let (k, shift, ctrl) = keys::position(layout, c).ok_or(format!("type: no key for {c:?}"))?;
                        let mut keys = Vec::new();
                        keys.extend(shift.then_some(LSHIFT));
                        keys.extend(ctrl.then_some(0xe0));
                        keys.push(k);
                        tap(&mut ops, &keys);
                    }
                }
                ("move", 2) => ops.push(Op::Move(num(0)?, num(1)?)),
                ("wheel", 1) => ops.push(Op::Wheel(num(0)?)),
                ("button", 1 | 2) => {
                    let b = match arg(0)?.as_str() {
                        "left" => 0,
                        "right" => 1,
                        "middle" => 2,
                        _ => return Err("button left|middle|right [down|up]".into()),
                    };
                    match args.get(1).map(|a| a.0.as_slice()) {
                        None => ops.extend([Op::Button(b, true), Op::Sleep(TAP_MS), Op::Button(b, false), Op::Sleep(TAP_MS)]),
                        Some(b"down") => ops.extend([Op::Button(b, true), Op::Sleep(TAP_MS)]),
                        Some(b"up") => ops.extend([Op::Button(b, false), Op::Sleep(TAP_MS)]),
                        _ => return Err("button left|middle|right [down|up]".into()),
                    }
                }
                ("release", 0) => ops.push(Op::Release),
                ("sleep", 1) => ops.push(Op::Sleep(duration(&arg(0)?)?)),
                _ => return Err(format!("unknown command or wrong number of words: {cmd}")),
            }
            Ok(())
        })()
        .map_err(|e| format!("line {line}: {e}"))?;
    }
    Ok(ops)
}

/// `ctrl+c`, `shift+f1`, `a`.
fn combination(layout: Layout, s: &str) -> Result<Vec<u8>, String> {
    s.split('+').map(|n| keys::named(layout, n).ok_or(format!("unknown key {n}"))).collect()
}

#[derive(Debug, PartialEq, Eq)]
pub enum Progress {
    Running,
    /// Write this picture to this file, then go on.
    Save(String, Picture),
    Done,
    Failed(String),
}

pub struct Runner {
    ops: VecDeque<Op>,
    /// Console output not yet matched by a `wait`.
    seen: Vec<u8>,
    since: Option<u64>,
    pace: (usize, u64),
    sent: usize,
    next_send: u64,
    /// The last picture no `shot` has taken.
    picture: Option<Shot>,
}

impl Runner {
    pub fn new(ops: Vec<Op>) -> Runner {
        Runner { ops: ops.into(), seen: Vec::new(), since: None, pace: (0, 0), sent: 0, next_send: 0, picture: None }
    }

    pub fn output(&mut self, console: &[u8]) {
        self.seen.extend_from_slice(console);
        if self.seen.len() > 1 << 17 {
            self.seen.drain(..1 << 16);
        }
    }

    pub fn picture(&mut self, shot: Shot) {
        self.picture = Some(shot);
    }

    /// Does what can be done now.
    pub fn step(&mut self, now: u64, line: &mut Line) -> Progress {
        while let Some(op) = self.ops.front() {
            // What was asked for before goes out first.
            if !line.drained() {
                return Progress::Running;
            }
            let input = matches!(op, Op::Key(..) | Op::Button(..) | Op::Move(..) | Op::Wheel(_) | Op::Release);
            if input && line.status().mode != Mode::Framed {
                let since = *self.since.get_or_insert(now);
                if now - since >= WAIT_MS {
                    return Progress::Failed("no answer from the board: keyboard and mouse cannot be sent".into());
                }
                return Progress::Running;
            }
            match op {
                Op::Wait { text, ms, line: n } => {
                    let found = if text.is_empty() { Some(0) } else { self.seen.windows(text.len()).position(|w| w == text) };
                    if let Some(i) = found {
                        self.seen.drain(..i + text.len());
                    } else {
                        let since = *self.since.get_or_insert(now);
                        if now - since >= *ms {
                            return Progress::Failed(format!("line {n}: timeout waiting for {:?}", String::from_utf8_lossy(text)));
                        }
                        return Progress::Running;
                    }
                }
                Op::Shot { file, ms, line: n } => match self.picture.take() {
                    Some(Ok(picture)) => {
                        let file = file.clone();
                        self.since = None;
                        self.ops.pop_front();
                        return Progress::Save(file, picture);
                    }
                    Some(Err(e)) => return Progress::Failed(format!("line {n}: picture spoilt: {e}")),
                    None => {
                        let since = *self.since.get_or_insert(now);
                        if now - since >= *ms {
                            return Progress::Failed(format!("line {n}: timeout waiting for a picture"));
                        }
                        return Progress::Running;
                    }
                },
                Op::Send(data) => {
                    if now < self.next_send {
                        return Progress::Running;
                    }
                    let (bytes, ms) = self.pace;
                    let end = if bytes == 0 { data.len() } else { data.len().min(self.sent + bytes) };
                    line.send_console(&data[self.sent..end]);
                    self.next_send = now + ms;
                    if end < data.len() {
                        self.sent = end;
                        return Progress::Running;
                    }
                    self.sent = 0;
                }
                Op::Pace { bytes, ms } => self.pace = (*bytes, *ms),
                Op::Key(k, down) => line.key(*k, *down),
                Op::Button(b, down) => line.button(*b, *down),
                Op::Move(x, y) => line.motion(*x, *y, 0),
                Op::Wheel(w) => line.motion(0, 0, *w),
                Op::Release => line.release_all(),
                Op::Sleep(ms) => {
                    let since = *self.since.get_or_insert(now);
                    if now - since < *ms {
                        return Progress::Running;
                    }
                }
            }
            self.since = None;
            self.ops.pop_front();
        }
        if line.drained() {
            Progress::Done
        } else {
            Progress::Running
        }
    }
}
